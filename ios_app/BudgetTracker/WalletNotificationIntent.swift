import Foundation
import AppIntents
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - On-Device FoundationModels Structured Output (iOS 26+)

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable(description: "Structured merchant cleaning and budget category classification for an Apple Wallet notification.")
struct WalletMerchantClassification {
    @Guide(description: "Clean, human-readable merchant brand name with POS prefixes (like SQ *, TST*, SP ), store numbers (#1234), and location suffixes removed.")
    var cleanMerchant: String

    @Guide(description: "Exact category name copied verbatim from the provided allowed categories list. Use \"Miscellaneous\" if uncertain.")
    var categoryName: String
}
#endif

// MARK: - Classification Result Model

struct WalletCategorizationResult {
    let categoryID: Int?
    let categoryName: String
    let merchant: String
    let subCategory: String?
    let tierLabel: String
}

// MARK: - Apple Wallet Notification Payload Parser

enum WalletNotificationParser {
    struct ParsedPayload {
        let cardTitle: String
        let rawMerchant: String
        let amountMagnitude: Double
        let isRefund: Bool
    }

    private static let ignoredPhrases: [String] = [
        "declined",
        "ready for apple pay",
        "added to wallet",
        "suspended",
        "removed",
        "payment not completed",
        "transaction failed"
    ]

    /// Returns a reason string if the notification represents a non-purchase Wallet alert that should be ignored.
    static func nonPurchaseIgnoreReason(cardTitle: String, merchantSubtitle: String, amountBody: String) -> String? {
        let combined = "\(cardTitle) \(merchantSubtitle) \(amountBody)".lowercased()
        for phrase in ignoredPhrases {
            if combined.contains(phrase) {
                return "Ignored non-purchase Apple Wallet notification (\"\(phrase)\")."
            }
        }
        return nil
    }

    /// Parses the formatted currency amount from the notification body.
    /// Supports formats such as "$116.00", "CA$116.00", "C$1,234.56", "116$", "116.50 $", "45,50 $", "+$45.00", "CAD 116.00".
    static func parsePositiveAmount(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Currency-prefixed amount: $116.00, CA$116.00, C$1,234.56, +$45.00, CAD 45.00
        let prefixPattern = #"(?:(?:CA|US|AU|NZ|HK|SG|MX|C|U)?[$€£¥]|(?:CAD|USD|EUR|GBP)\s*)\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)"#
        if let rawNum = firstRegexCapture(pattern: prefixPattern, in: trimmed, options: [.caseInsensitive]),
           let value = normalizeNumericString(rawNum), value > 0 {
            return value
        }

        // 2. Currency-suffixed amount: 116$, 116.50 $, 45,50 $, 116.00 CAD
        let suffixPattern = #"([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)\s*(?:[$€£¥]|(?:CAD|USD|EUR|GBP)\b)"#
        if let rawNum = firstRegexCapture(pattern: suffixPattern, in: trimmed, options: [.caseInsensitive]),
           let value = normalizeNumericString(rawNum), value > 0 {
            return value
        }

        // 3. Standalone numeric body (e.g., "116.00" or "+45.00")
        let standalonePattern = #"^\s*[+-]?\s*([0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:[.,][0-9]{1,2})?)\s*$"#
        if let rawNum = firstRegexCapture(pattern: standalonePattern, in: trimmed),
           let value = normalizeNumericString(rawNum), value > 0 {
            return value
        }

        return nil
    }

    /// Detects whether the Wallet notification represents a refund or merchant credit.
    /// Avoids false positives on card names containing "Credit Card".
    static func detectRefund(cardTitle: String, merchantSubtitle: String, amountBody: String) -> Bool {
        let trimmedBody = amountBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerBody = trimmedBody.lowercased()
        let lowerSub = merchantSubtitle.lowercased()
        let lowerTitle = cardTitle.lowercased()

        // Leading "+" on amount body or right before a currency/number token (e.g. "+$45.00", "+CA$45.00", "+45$")
        if trimmedBody.hasPrefix("+") {
            return true
        }
        let plusAmountPattern = #"(?:^|\s)\+\s*(?:(?:CA|US|C|U)?[$€£¥]|CAD|USD)?\s*\d"#
        if firstRegexCapture(pattern: plusAmountPattern, in: trimmedBody, options: [.caseInsensitive]) != nil {
            return true
        }

        // Explicit "refund" anywhere in payload
        if lowerBody.contains("refund") || lowerSub.contains("refund") || lowerTitle.contains("refund") {
            return true
        }

        // "credit" in body or subtitle (excluding generic "credit card" phrasing)
        let bodyWithoutCard = lowerBody.replacingOccurrences(of: "credit card", with: "")
        let subWithoutCard = lowerSub.replacingOccurrences(of: "credit card", with: "")
        if bodyWithoutCard.contains("credit") || subWithoutCard.contains("credit") {
            return true
        }

        // In title, only treat explicit credit-adjustment wording as a refund
        if lowerTitle.contains("credit memo") || lowerTitle.contains("statement credit") || lowerTitle.contains("merchant credit") {
            return true
        }

        return false
    }

    enum ParseOutcome {
        case parsed(ParsedPayload)
        case ignored(String)
    }

    /// Resolves both multi-card (`Title = Card`, `Subtitle = Merchant`) and single-card (`Title = Merchant`, `Subtitle = ""`)
    /// Apple Wallet notification layouts.
    static func parsePayload(
        cardTitle rawTitle: String?,
        merchantSubtitle rawSubtitle: String?,
        amountBody rawBody: String?,
        knownAccounts: [Account]
    ) -> ParseOutcome {
        let title = (rawTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = (rawSubtitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (rawBody ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if let ignoreReason = nonPurchaseIgnoreReason(cardTitle: title, merchantSubtitle: subtitle, amountBody: body) {
            return .ignored(ignoreReason)
        }

        // Parse positive numeric amount from Body (falling back to Subtitle only if Body is empty)
        let amountSource = body.isEmpty ? subtitle : body
        guard let amountMagnitude = parsePositiveAmount(from: amountSource) else {
            return .ignored("Ignored Apple Wallet notification: no valid positive amount found.")
        }

        let isRefund = detectRefund(cardTitle: title, merchantSubtitle: subtitle, amountBody: body)

        let resolvedCardTitle: String
        let resolvedRawMerchant: String

        if !subtitle.isEmpty {
            // Standard multi-card layout: Title = Card Name, Subtitle = Merchant Name
            resolvedCardTitle = title
            resolvedRawMerchant = subtitle
        } else if !title.isEmpty {
            // Single-card layout: iOS often puts Merchant in Title and leaves Subtitle empty.
            // Handle the edge case where Title actually matches a known card AND Body includes a merchant suffix (e.g. "$15.00 at Starbucks").
            if let bodyMerchant = extractMerchantSuffix(from: body),
               looksLikeKnownCard(title, accounts: knownAccounts) {
                resolvedCardTitle = title
                resolvedRawMerchant = bodyMerchant
            } else {
                resolvedCardTitle = ""
                resolvedRawMerchant = title
            }
        } else if let bodyMerchant = extractMerchantSuffix(from: body) {
            resolvedCardTitle = ""
            resolvedRawMerchant = bodyMerchant
        } else {
            resolvedCardTitle = ""
            resolvedRawMerchant = "Apple Wallet Purchase"
        }

        return .parsed(ParsedPayload(
            cardTitle: resolvedCardTitle,
            rawMerchant: resolvedRawMerchant,
            amountMagnitude: amountMagnitude,
            isRefund: isRefund
        ))
    }

    /// Strips POS prefixes, store numbers, reference codes, and city/province suffixes from raw merchant names.
    static func cleanMerchantName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "Apple Wallet Purchase" }

        let prefixRegex = #"^(?:SQ\s*\*|TST\s*\*|SP\s*\*|SP\s+|PP\s*\*|PAYPAL\s*\*|GOOGLE\s*\*|DD\s*\*|DOORDASH\s*\*|POS\s+(?:PURCHASE|DEBIT)\s*|VISA\s+DEBIT\s*|INTERAC\s+(?:PURCHASE\s*)?|WWW\.)\s*"#
        s = replacingRegex(pattern: prefixRegex, in: s, with: "", options: [.caseInsensitive])

        // Normalize common gateway merchant prefixes
        let lower = s.lowercased()
        if lower.hasPrefix("amzn mktp") || lower.hasPrefix("amazon.ca") || lower.hasPrefix("amazon.com") {
            return "Amazon"
        }
        if lower.hasPrefix("uber *eats") || lower.hasPrefix("uber*eats") || lower.hasPrefix("ubereats") {
            return "Uber Eats"
        }
        if lower.hasPrefix("uber *trip") || lower.hasPrefix("uber*trip") {
            return "Uber"
        }

        // Remove asterisk order/reference codes (e.g., *AB12CD34)
        s = replacingRegex(pattern: #"[\*/][A-Z0-9]{5,}"#, in: s, with: " ", options: [.caseInsensitive])

        // Remove store numbers (#1042, # 33491, W1248, long 5+ digit IDs)
        s = replacingRegex(pattern: #"#\s*\d*"#, in: s, with: " ")
        s = replacingRegex(pattern: #"\b[A-Z]\d{3,6}\b"#, in: s, with: " ")
        s = replacingRegex(pattern: #"\b\d{5,}\b"#, in: s, with: " ")

        // Strip trailing Canadian/US city & province/state codes
        let locationSuffix = #"(?:\s+(?:DOWNTOWN\s+)?(?:TORONTO|TORONT|OTTAWA|VANCOUVER|MONTREAL|CALGARY|EDMONTON|MISSISSAUGA|BRAMPTON|HAMILTON|MARKHAM|VAUGHAN|OAKVILLE|BURLINGTON|WATERLOO|KITCHENER|LONDON|WINNIPEG|HALIFAX|VICTORIA|QUEBEC|LAVAL|NORTH YORK|SCARBOROUGH|ETOBICOKE))*(?:\s+(?:ON|BC|AB|QC|MB|SK|NS|NB|NL|PE|CA|CAN|US))?$"#
        s = replacingRegex(pattern: locationSuffix, in: s, with: "", options: [.caseInsensitive])

        // Strip trailing 3-4 digit store numbers
        s = replacingRegex(pattern: #"\s+\d{3,4}$"#, in: s, with: "")

        // Collapse whitespace and trim stray punctuation
        s = replacingRegex(pattern: #"\s+"#, in: s, with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -*/•|"))

        guard !s.isEmpty else { return raw.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Only title-case strings that arrive in ALL CAPS (or all lowercase) so brands like "McDonald's" or "lululemon" keep their styling
        let hasLower = s.rangeOfCharacter(from: .lowercaseLetters) != nil
        let hasUpper = s.rangeOfCharacter(from: .uppercaseLetters) != nil
        if !hasLower || !hasUpper {
            let acronyms: Set<String> = [
                "TTC", "LCBO", "SAQ", "H&M", "IKEA", "BMO", "CIBC", "RBC", "TD",
                "AMEX", "KFC", "A&W", "T&T", "MEC", "YMCA", "GO", "UP", "BIXI",
                "STM", "OC", "YRT", "HSR", "GNC", "CB2", "ROM", "AGO", "RMT", "ETS"
            ]
            let words = s.split(separator: " ").map { token -> String in
                let word = String(token)
                let upper = word.uppercased()
                if acronyms.contains(upper) {
                    return upper
                }
                if word.contains("&") || word.contains("/") || word.contains(".") {
                    return word.localizedCapitalized
                }
                return word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }
            return words.joined(separator: " ")
        }

        return s
    }

    private static func extractMerchantSuffix(from body: String) -> String? {
        let patterns = [
            #"(?:at|from|to)\s+(.+)$"#,
            #"[•\-–]\s*([A-Za-z][^\n]+)$"#
        ]
        for pattern in patterns {
            if let captured = firstRegexCapture(pattern: pattern, in: body, options: [.caseInsensitive]) {
                let cleaned = captured.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.count >= 2 {
                    return cleaned
                }
            }
        }
        return nil
    }

    private static func looksLikeKnownCard(_ title: String, accounts: [Account]) -> Bool {
        let lower = title.lowercased()
        let cardHints = ["visa", "mastercard", "amex", "american express", "cobalt", "momentum", "dividend", "debit", "card"]
        if cardHints.contains(where: { lower.contains($0) }) {
            return true
        }
        return accounts.contains(where: { acc in
            let accLower = acc.name.lowercased()
            return !accLower.isEmpty && (lower.contains(accLower) || accLower.contains(lower))
        })
    }

    private static func normalizeNumericString(_ raw: String) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        if s.contains(",") && s.contains(".") {
            s = s.replacingOccurrences(of: ",", with: "")
        } else if s.contains(",") {
            // Detect decimal comma (e.g., French Canadian "45,50") vs thousands separator ("1,200")
            if let lastComma = s.lastIndex(of: ",") {
                let fractionalCount = s.distance(from: s.index(after: lastComma), to: s.endIndex)
                if fractionalCount == 2 {
                    s = s.replacingOccurrences(of: ",", with: ".")
                } else {
                    s = s.replacingOccurrences(of: ",", with: "")
                }
            }
        }

        guard let value = Double(s), value.isFinite else { return nil }
        return value
    }

    private static func firstRegexCapture(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let fullRange = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: fullRange) else { return nil }
        let targetIndex = match.numberOfRanges > 1 ? 1 : 0
        guard let swiftRange = Range(match.range(at: targetIndex), in: text) else { return nil }
        return String(text[swiftRange])
    }

    private static func replacingRegex(
        pattern: String,
        in text: String,
        with replacement: String,
        options: NSRegularExpression.Options = []
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
        let fullRange = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: fullRange, withTemplate: replacement)
    }
}

// MARK: - Account Resolution Helper

enum WalletAccountResolver {
    private static let institutionAliases: [(keywords: [String], canonical: String)] = [
        (["american express", "amex"], "AMEX"),
        (["scotiabank", "scotia"], "Scotiabank"),
        (["cibc"], "CIBC"),
        (["td canada", "td bank", "td "], "TD"),
        (["rbc", "royal bank"], "RBC"),
        (["bmo", "bank of montreal"], "BMO"),
        (["rogers"], "Rogers"),
        (["wealthsimple", "ws cash"], "Wealthsimple"),
        (["tangerine"], "Tangerine"),
        (["simplii"], "Simplii"),
        (["mbna"], "MBNA"),
        (["pc financial", "president's choice"], "PC Financial"),
        (["triangle", "canadian tire bank"], "Triangle"),
        (["national bank", "bnc"], "National Bank"),
        (["desjardins"], "Desjardins"),
        (["eq bank"], "EQ Bank"),
        (["neo financial", "neo "], "Neo")
    ]

    private static let cardProductKeywords: [String] = [
        "cobalt", "momentum", "dividend", "aventura", "avion", "aeroplan",
        "scene+", "scene", "passport", "simplycash", "eclipse", "world elite",
        "cashback", "cash back", "platinum", "gold", "emerald", "ion+", "ion",
        "westjet", "bonvoy", "marriott", "preferred", "privilege", "infinite",
        "triangle", "optimum", "rogers red", "rogers", "cash", "chequing",
        "checking", "debit", "savings"
    ]

    private static let stopWords: Set<String> = [
        "card", "credit", "apple", "pay", "wallet", "the", "my", "personal",
        "business", "account", "bank", "canada", "canadian", "for", "and"
    ]

    /// Matches `cardTitle` against `db.accounts` using `DatabaseManager.resolveMatchingAccount(...)`,
    /// fuzzy card product / token matching, and falls back to the first credit account or first available account.
    static func resolveAccount(cardTitle: String, db: DatabaseManager) -> Account? {
        let trimmed = cardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !db.accounts.isEmpty else { return nil }

        if !trimmed.isEmpty {
            let lowerTitle = trimmed.lowercased()
            let detectedInstitution = detectInstitution(from: lowerTitle)
            let wantsDebit = lowerTitle.contains("debit") || lowerTitle.contains("chequing") || lowerTitle.contains("checking") || lowerTitle.contains("interac")

            // 1. Direct DatabaseManager label/4-digit match (no institution yet so exact card name wins over bank-wide match)
            if let directMatch = db.resolveMatchingAccount(accountLabel: trimmed, institution: nil, accountHint: nil) {
                return directMatch
            }

            // 2. Fuzzy card product keyword & token scoring across all accounts
            let titleTokens = tokenize(lowerTitle)
            var bestAccount: Account? = nil
            var bestScore = 0

            for account in db.accounts {
                let haystack = "\(account.name) \(account.institution) \(account.accountNumber ?? "")".lowercased()
                let accountTokens = Set(tokenize(haystack))
                var score = 0

                // High-signal product keyword match (e.g., "cobalt", "momentum", "dividend")
                for keyword in cardProductKeywords {
                    if lowerTitle.contains(keyword) && haystack.contains(keyword) {
                        score += 50
                    }
                }

                // Institution alias match
                if let inst = detectedInstitution {
                    let instLower = inst.lowercased()
                    if account.institution.lowercased().contains(instLower) || account.name.lowercased().contains(instLower) {
                        score += 20
                    }
                }

                // General meaningful token overlap
                for token in titleTokens where token.count >= 3 {
                    if accountTokens.contains(token) {
                        score += 15
                    } else if haystack.contains(token) {
                        score += 10
                    }
                }

                // Account type alignment bonus (prefer credit cards for Apple Wallet unless explicitly debit/chequing)
                if score > 0 {
                    if wantsDebit && account.type == .debit {
                        score += 12
                    } else if !wantsDebit && account.isLiability {
                        score += 8
                    }
                }

                if score > bestScore {
                    bestScore = score
                    bestAccount = account
                }
            }

            if let matched = bestAccount, bestScore >= 20 {
                return matched
            }

            // 3. Institution-level fallback via DatabaseManager.resolveMatchingAccount
            if let inst = detectedInstitution {
                // Prefer matching liability/debit account type when multiple accounts belong to the same bank
                let instLower = inst.lowercased()
                let instAccounts = db.accounts.filter {
                    $0.institution.lowercased().contains(instLower) ||
                    $0.name.lowercased().contains(instLower) ||
                    (!$0.institution.isEmpty && instLower.contains($0.institution.lowercased()))
                }
                if wantsDebit, let debitMatch = instAccounts.first(where: { $0.type == .debit }) {
                    return debitMatch
                }
                if !wantsDebit, let creditMatch = instAccounts.first(where: { $0.isLiability }) {
                    return creditMatch
                }
                if let resolved = db.resolveMatchingAccount(accountLabel: trimmed, institution: inst, accountHint: nil) {
                    return resolved
                }
            }
        }

        // 4. Default fallback: first credit account (isLiability == true), otherwise first available account
        if let firstCredit = db.accounts.first(where: { $0.isLiability }) {
            return firstCredit
        }
        return db.accounts.first
    }

    private static func detectInstitution(from lowerTitle: String) -> String? {
        for entry in institutionAliases {
            if entry.keywords.contains(where: { lowerTitle.contains($0) }) {
                return entry.canonical
            }
        }
        if lowerTitle == "td" || lowerTitle.hasPrefix("td ") || lowerTitle.contains(" td ") {
            return "TD"
        }
        return nil
    }

    private static func tokenize(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !stopWords.contains($0) }
    }
}

// MARK: - 3-Tier Merchant Categorization Pipeline

enum WalletMerchantClassifier {
    private struct KeywordRule {
        let category: String
        let substrings: [String]
        let wordBoundaryTokens: [String]
    }

    /// Tier 2 Canadian retail keyword rules ordered by specificity so compound brands
    /// (e.g. "Uber Eats" vs "Uber", "Costco Gas" vs "Costco") always resolve accurately.
    private static let canadianRetailRules: [KeywordRule] = [
        // 1. Food delivery & coffee / dining (checked before generic rideshare like "Uber")
        KeywordRule(
            category: "Food & Drink",
            substrings: [
                "uber eats", "ubereats", "doordash", "skip the dishes", "skipthedishes", "fantuan", "ritual",
                "tim hortons", "starbucks", "second cup", "pilot coffee", "balzac", "jimmy's coffee",
                "aroma espresso", "bridgehead", "dark horse espresso", "dineen coffee", "sam james",
                "mcdonald", "wendy's", "wendys", "burger king", "harvey's", "harveys", "mary brown",
                "popeyes", "subway", "chipotle", "osmow", "shelby's", "tahini's", "lazeez", "shawarma",
                "pita pit", "swiss chalet", "nando's", "nandos", "chick-fil-a", "five guys", "shake shack",
                "dairy queen", "baskin robbins", "cobs bread", "panera", "domino's", "dominos",
                "pizza pizza", "pizzaiolo", "papa john", "little caesars", "pizza nova", "boston pizza",
                "earls", "cactus club", "joey ", "moxies", "the keg", "jack astor", "milestones",
                "montana's", "kelseys", "east side mario", "st-hubert", "cora ", "ihop", "denny's",
                "chatime", "gong cha", "coco fresh", "tiger sugar", "the alley", "real fruit bubble",
                "coffee", "cafe", "café", "bakery", "bistro", "restaurant", "grill", "kitchen",
                "sushi", "ramen", "noodle", "taco", "burrito", "poke", "diner", "brewery", "taproom",
                "eatery", "gelato", "ice cream", "donut", "doughnut", "bagel", "steakhouse",
                "boba", "bubble tea", "espresso", "roaster", "brasserie", "trattoria", "pizzeria"
            ],
            wordBoundaryTokens: ["a&w", "kfc", "pho", "pub", "bbq"]
        ),
        // 2. Fuel & transit (checked before Costco Wholesale so "Costco Gas" maps to Transportation)
        KeywordRule(
            category: "Transportation",
            substrings: [
                "costco gas", "canadian tire gas", "petro-canada", "petro canada", "esso ", "esso#",
                "shell ", "shell#", "mobil ", "ultramar", "pioneer energy", "pioneer gas", "husky",
                "chevron", "irving oil", "co-op gas", "circle k", "mac's", "couche-tard", "gas bar",
                "presto", "go transit", "up express", "translink", "compass card", "oc transpo",
                "calgary transit", "miway", "bike share", "bixi", "lyft", "uber", "beck taxi",
                "via rail", "air canada", "westjet", "porter airlines", "flair airlines", "sunwing",
                "green p", "impark", "indigo park", "honkmobile", "honk ", "easypark", "parking",
                "407 etr", "communauto", "zipcar", "enterprise rent", "hertz", "avis", "budget rent",
                "supercharger", "flo ev", "chargepoint", "electrify canada", "transit", "taxi"
            ],
            wordBoundaryTokens: ["ttc", "stm", "opus", "yrt", "ets", "cab", "esso", "shell"]
        ),
        // 3. Grocery & supermarkets
        KeywordRule(
            category: "Grocery",
            substrings: [
                "loblaws", "no frills", "nofrills", "metro ", "sobeys", "freshco", "farm boy",
                "food basics", "fortinos", "zehrs", "real canadian superstore", "superstore",
                "your independent grocer", "independent grocer", "valu-mart", "valumart",
                "maxi ", "provigo", "safeway", "save-on-foods", "save on foods", "thrifty foods",
                "t&t supermarket", "h mart", "hmart", "galleria supermarket", "whole foods",
                "longo's", "longos", "bulk barn", "adonis", "nations fresh", "rabba",
                "pusateri", "eataly", "m&m food market", "costco", "walmart", "wal-mart",
                "supermarket", "grocery", "groceries", "grocer", "butcher", "produce", "food mart"
            ],
            wordBoundaryTokens: ["iga", "t&t", "metro", "maxi"]
        ),
        // 4. Health Care & pharmacies
        KeywordRule(
            category: "Health Care",
            substrings: [
                "shoppers drug", "pharmaprix", "rexall", "jean coutu", "london drugs", "lawtons",
                "pharma plus", "guardian pharmacy", "ida pharmacy", "pharmacy", "drug mart",
                "dental", "dentist", "orthodont", "optomet", "optical", "clearly.ca", "warby parker",
                "hakim optical", "clinic", "medical", "hospital", "physio", "chiro",
                "massage therapy", "osteopath", "therapist", "counselling", "counseling",
                "lifelabs", "dynacare", "healthy planet", "well.ca", "popeye's supplements",
                "supplement", "health care", "healthcare", "doctor", "urgent care"
            ],
            wordBoundaryTokens: ["rmt", "gnc"]
        ),
        // 5. Personal Care & beauty
        KeywordRule(
            category: "Personal Care",
            substrings: [
                "sephora", "mac cosmetics", "lush", "bath & body", "bath and body", "the body shop",
                "aesop", "kiehl", "sally beauty", "chatters", "first choice hair", "great clips",
                "supercuts", "magicuts", "barber", "barbershop", "salon", "haircut", "hair studio",
                "nails", "nail bar", "manicure", "pedicure", "waxing", "lash", "brow", "facial",
                "skincare", "cosmetics", "beauty", "dry clean", "cleaners", "laundromat"
            ],
            wordBoundaryTokens: ["spa"]
        ),
        // 6. Membership, gyms & digital subscriptions
        KeywordRule(
            category: "Membership",
            substrings: [
                "goodlife", "equinox", "altea", "la fitness", "planet fitness", "fit4less",
                "anytime fitness", "ymca", "orangetheory", "f45", "barry's", "soulcycle",
                "peloton", "classpass", "apple.com/bill", "icloud", "apple one", "spotify",
                "netflix", "disney+", "disney plus", "crave", "prime video", "amazon prime",
                "youtube", "google one", "chatgpt", "openai", "anthropic", "claude", "github",
                "notion", "adobe", "microsoft 365", "dropbox", "1password", "audible", "kindle",
                "patreon", "substack", "nytimes", "globe and mail", "membership", "subscription",
                "fitness"
            ],
            wordBoundaryTokens: ["gym"]
        ),
        // 7. Social Life & entertainment
        KeywordRule(
            category: "Social Life",
            substrings: [
                "cineplex", "landmark cinemas", "cinema", "theatre", "theater", "lcbo",
                "the beer store", "beer store", "wine rack", "bcldb", "ticketmaster", "stubhub",
                "live nation", "rec room", "bowling", "arcade", "escape room", "karaoke",
                "concert", "nightclub", "lounge", "museum", "aquarium", "ripley's", "cn tower",
                "canada's wonderland", "wonderland", "topgolf", "dave & buster", "billiards",
                "comedy club"
            ],
            wordBoundaryTokens: ["saq", "rom", "ago"]
        ),
        // 8. Shopping & general retail
        KeywordRule(
            category: "Shopping",
            substrings: [
                "amazon", "amzn", "abercrombie", "aritzia", "lululemon", "uniqlo", "zara",
                "hm.com", "old navy", "banana republic", "roots", "simons", "hudson's bay",
                "the bay", "holt renfrew", "nordstrom", "winners", "marshalls", "homesense",
                "mango", "club monaco", "frank and oak", "rw&co", "reitmans", "dynamite",
                "garage clothing", "urban outfitters", "anthropologie", "free people",
                "nike", "adidas", "foot locker", "sport chek", "sportchek", "mountain equipment",
                "decathlon", "indigo", "chapters", "coles", "best buy", "apple store",
                "canadian tire", "home depot", "home hardware", "rona", "lowe's", "lowes",
                "ikea", "structube", "crate & barrel", "west elm", "williams sonoma",
                "staples", "dollarama", "dollar tree", "miniso", "muji", "daiso", "giant tiger",
                "pet valu", "petsmart", "ren's pets", "ssense", "farfetch", "etsy", "ebay",
                "temu", "shein", "wayfair", "target", "apparel", "clothing", "footwear", "boutique"
            ],
            wordBoundaryTokens: ["h&m", "gap", "mec", "cb2", "cos"]
        ),
        // 9. Bonus: Canadian telecom & utilities
        KeywordRule(
            category: "Housing & Utilities",
            substrings: [
                "rogers wireless", "bell canada", "bell mobility", "telus", "fido", "koodo",
                "virgin plus", "freedom mobile", "public mobile", "fizz", "videotron",
                "teksavvy", "beanfield", "toronto hydro", "hydro one", "bc hydro",
                "hydro-quebec", "enbridge", "alectra", "epcor", "enmax"
            ],
            wordBoundaryTokens: []
        )
    ]

    /// Runs the 3-tier categorization waterfall:
    /// - Tier 1: SQLite historical transaction match (0 ms)
    /// - Tier 2: Canadian retail keyword rules (< 1 ms)
    /// - Tier 3: On-device `FoundationModels` structured classification (iOS 26+ when available), falling back to "Miscellaneous"
    @MainActor
    static func classify(rawMerchant: String, db: DatabaseManager) async -> WalletCategorizationResult {
        let cleanedFallback = WalletNotificationParser.cleanMerchantName(rawMerchant)
        let categories = db.categories

        // MARK: Tier 1 — SQLite Historical Match (0 ms)
        if let historical = matchTier1Historical(
            rawMerchant: rawMerchant,
            cleanedMerchant: cleanedFallback,
            transactions: db.transactions,
            categories: categories
        ) {
            return historical
        }

        // MARK: Tier 2 — Canadian Retail Keyword Rules (< 1 ms)
        if let ruleMatch = matchTier2CanadianRules(
            rawMerchant: rawMerchant,
            cleanedMerchant: cleanedFallback,
            categories: categories
        ) {
            return ruleMatch
        }

        // MARK: Tier 3 — On-Device FoundationModels Fallback (iOS 26+)
        if let llmMatch = await matchTier3FoundationModels(
            rawMerchant: rawMerchant,
            cleanedFallback: cleanedFallback,
            categories: categories
        ) {
            return llmMatch
        }

        // Final fallback: Miscellaneous
        let miscCat = resolveCategory(named: "Miscellaneous", in: categories)
        return WalletCategorizationResult(
            categoryID: miscCat?.id,
            categoryName: miscCat?.name ?? "Miscellaneous",
            merchant: cleanedFallback,
            subCategory: nil,
            tierLabel: "Fallback"
        )
    }

    // MARK: - Tier 1 Implementation

    private static func matchTier1Historical(
        rawMerchant: String,
        cleanedMerchant: String,
        transactions: [Transaction],
        categories: [Category]
    ) -> WalletCategorizationResult? {
        let rawLower = rawMerchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanedLower = cleanedMerchant.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !rawLower.isEmpty || !cleanedLower.isEmpty else { return nil }

        var bestTx: Transaction? = nil
        var bestScore = 0

        // `db.transactions` is already ordered newest-first (`ORDER BY date DESC, created_at DESC`)
        for tx in transactions {
            guard tx.source != "transfer",
                  tx.categoryID != nil,
                  let catName = tx.categoryName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !catName.isEmpty else {
                continue
            }

            let txMerch = tx.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
            let txMerchLower = txMerch.lowercased()
            guard txMerchLower.count >= 3 else { continue }

            var score = 0
            if txMerchLower == rawLower || txMerchLower == cleanedLower {
                // Exact match gets highest priority
                score = 1_000 + txMerchLower.count
            } else if rawLower.contains(txMerchLower) || cleanedLower.contains(txMerchLower) {
                // Historical merchant is a substring of incoming Wallet merchant (e.g., "Pilot Coffee" in "SQ *PILOT COFFEE TORONTO")
                score = 500 + txMerchLower.count
            } else if (rawLower.count >= 4 && txMerchLower.contains(rawLower)) ||
                      (cleanedLower.count >= 4 && txMerchLower.contains(cleanedLower)) {
                // Incoming Wallet merchant is a substring of historical merchant
                score = 300 + min(rawLower.count, cleanedLower.count)
            }

            if score > 0 {
                // Prefer non-Miscellaneous historical categorizations over Miscellaneous when tied
                if catName.caseInsensitiveCompare("Miscellaneous") != .orderedSame {
                    score += 50
                }
                // Strictly `>` preserves the most recent transaction on tie
                if score > bestScore {
                    bestScore = score
                    bestTx = tx
                    // Short-circuit immediately on an exact non-Miscellaneous match
                    if score >= 1_050 {
                        break
                    }
                }
            }
        }

        guard let matched = bestTx else { return nil }
        let resolvedCategory = categories.first(where: { $0.id == matched.categoryID })
            ?? resolveCategory(named: matched.categoryName ?? "Miscellaneous", in: categories)

        return WalletCategorizationResult(
            categoryID: resolvedCategory?.id ?? matched.categoryID,
            categoryName: resolvedCategory?.name ?? matched.categoryName ?? "Miscellaneous",
            merchant: matched.merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            subCategory: matched.subCategory,
            tierLabel: "Tier 1 (History)"
        )
    }

    // MARK: - Tier 2 Implementation

    private static func matchTier2CanadianRules(
        rawMerchant: String,
        cleanedMerchant: String,
        categories: [Category]
    ) -> WalletCategorizationResult? {
        let normalized = "\(rawMerchant) \(cleanedMerchant)".lowercased()

        for rule in canadianRetailRules {
            let matchedSubstring = rule.substrings.contains(where: { normalized.contains($0) })
            let matchedBoundary = !matchedSubstring && rule.wordBoundaryTokens.contains(where: { matchesWordBoundary($0, in: normalized) })

            if matchedSubstring || matchedBoundary {
                let cat = resolveCategory(named: rule.category, in: categories)
                return WalletCategorizationResult(
                    categoryID: cat?.id,
                    categoryName: cat?.name ?? rule.category,
                    merchant: cleanedMerchant,
                    subCategory: nil,
                    tierLabel: "Tier 2 (Canadian Retail Rules)"
                )
            }
        }
        return nil
    }

    private static func matchesWordBoundary(_ token: String, in text: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: token)
        let pattern = #"(?:^|[^a-z0-9])"# + escaped + #"(?:$|[^a-z0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    // MARK: - Tier 3 Implementation (On-Device FoundationModels)

    private static func matchTier3FoundationModels(
        rawMerchant: String,
        cleanedFallback: String,
        categories: [Category]
    ) async -> WalletCategorizationResult? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else {
                return nil
            }

            let allowedNames = categories.map(\.name).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard !allowedNames.isEmpty else { return nil }

            let categoriesList = allowedNames.joined(separator: ", ")
            let instructions = """
                You are an on-device personal finance merchant classifier.
                Given a raw merchant string from an Apple Wallet push notification:
                1. Set cleanMerchant to the concise brand name with POS prefixes (SQ *, TST*, SP ), store numbers, and city/province suffixes removed.
                2. Set categoryName to ONE exact category copied verbatim from this list: [\(categoriesList)].
                If you are unsure, choose "Miscellaneous".
                """

            let session = LanguageModelSession(instructions: instructions)
            let prompt = "Classify this Apple Wallet merchant: \(rawMerchant)"
            let options = GenerationOptions(sampling: .greedy)

            do {
                let response = try await session.respond(
                    to: prompt,
                    generating: WalletMerchantClassification.self,
                    options: options
                )
                let generated = response.content
                let cleanedName = generated.cleanMerchant.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalMerchant = cleanedName.isEmpty ? cleanedFallback : cleanedName

                let suggestedCat = generated.categoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                let matchedCategory = resolveCategory(named: suggestedCat, in: categories)
                    ?? resolveCategory(named: "Miscellaneous", in: categories)

                return WalletCategorizationResult(
                    categoryID: matchedCategory?.id,
                    categoryName: matchedCategory?.name ?? "Miscellaneous",
                    merchant: finalMerchant,
                    subCategory: nil,
                    tierLabel: "Tier 3 (FoundationModels)"
                )
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    private static func resolveCategory(named candidate: String, in categories: [Category]) -> Category? {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Exact case-insensitive match
        if let exact = categories.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exact
        }

        // 2. Substring match fallback (e.g., if LLM returns extra punctuation around a category name)
        let lowerCandidate = trimmed.lowercased()
        if let partial = categories.first(where: { lowerCandidate.contains($0.name.lowercased()) }) {
            return partial
        }

        return nil
    }
}

// MARK: - AppIntent: Background Apple Wallet Notification Logger

struct LogWalletNotificationIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Wallet Notification"
    static var description = IntentDescription(
        "Silently logs an Apple Wallet push notification transaction in the background using duplicate protection and a 3-tier merchant categorization pipeline.",
        categoryName: "Transactions"
    )

    /// Must stay false so iOS Shortcuts Notification automations execute silently while the iPhone is locked.
    static var openAppWhenRun: Bool = false

    @Parameter(
        title: "Card Title",
        description: "The Apple Wallet notification Title (card display name, or merchant name on single-card Wallet setups)."
    )
    var cardTitle: String?

    @Parameter(
        title: "Merchant Subtitle",
        description: "The Apple Wallet notification Subtitle (raw merchant name)."
    )
    var merchantSubtitle: String?

    @Parameter(
        title: "Amount Body",
        description: "The Apple Wallet notification Body (formatted dollar amount such as \"$116.00\", \"CA$116.00\", or \"+$45.00\")."
    )
    var amountBody: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log Wallet Notification \(\.$amountBody) at \(\.$merchantSubtitle) on \(\.$cardTitle)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let db = DatabaseManager.shared

        // Ensure DatabaseManager.init()'s initial DispatchQueue.main.async refreshData() has applied on cold background launches.
        if db.categories.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }

        // 1. Filter non-purchase notifications and parse card / merchant / amount / refund fields
        let parsed: WalletNotificationParser.ParsedPayload
        switch WalletNotificationParser.parsePayload(
            cardTitle: cardTitle,
            merchantSubtitle: merchantSubtitle,
            amountBody: amountBody,
            knownAccounts: db.accounts
        ) {
        case .parsed(let payload):
            parsed = payload
        case .ignored(let ignoreMessage):
            return .result(value: ignoreMessage, dialog: "\(ignoreMessage)")
        }

        // 2. Resolve matching account so balances update accurately
        let resolvedAccount = WalletAccountResolver.resolveAccount(cardTitle: parsed.cardTitle, db: db)
        let resolvedAccountID = resolvedAccount?.id
        let accountDisplayName = resolvedAccount?.name ?? (parsed.cardTitle.isEmpty ? "Default Account" : parsed.cardTitle)

        // 3. Idempotency guard: abort if an identical amount for the resolved account was logged in the past 120 seconds
        let signedAmount = parsed.isRefund ? -parsed.amountMagnitude : parsed.amountMagnitude
        let currency = UserDefaults.standard.string(forKey: "selectedCurrencySymbol") ?? "$"
        let formattedAmount = String(format: "%@%.2f", currency, parsed.amountMagnitude)

        if db.hasRecentDuplicateTransaction(amount: signedAmount, accountID: resolvedAccountID, withinSeconds: 120) {
            let duplicateMessage = "Skipped duplicate Wallet transaction: \(formattedAmount) on \(accountDisplayName) was already logged within the last 120 seconds."
            return .result(value: duplicateMessage, dialog: "\(duplicateMessage)")
        }

        // 4. Categorize via 3-tier waterfall (SQLite history -> Canadian retail rules -> iOS 26 FoundationModels -> Miscellaneous)
        let classification = await WalletMerchantClassifier.classify(
            rawMerchant: parsed.rawMerchant,
            db: db
        )

        // Ensure target category ID exists in SQLite
        var targetCategoryID = classification.categoryID
        if targetCategoryID == nil {
            targetCategoryID = db.getCategoryID(name: classification.categoryName)
                ?? db.getCategoryID(name: "Miscellaneous")
        }

        // 5. Persist transaction and atomically update account balance
        let txSource = parsed.isRefund ? "refund" : "ai"
        let auditNote: String = {
            var parts: [String] = ["Apple Wallet"]
            if !parsed.cardTitle.isEmpty {
                parts.append(parsed.cardTitle)
            }
            if parsed.rawMerchant.caseInsensitiveCompare(classification.merchant) != .orderedSame {
                parts.append("Raw: \(parsed.rawMerchant)")
            }
            return parts.joined(separator: " • ")
        }()

        db.addTransaction(
            date: Date(),
            amount: signedAmount,
            categoryID: targetCategoryID,
            merchant: classification.merchant,
            subCategory: classification.subCategory,
            notes: auditNote,
            source: txSource,
            accountID: resolvedAccountID
        )

        let kindLabel = parsed.isRefund ? "refund" : "expense"
        let summaryMessage = "Logged \(kindLabel) of \(formattedAmount) at \(classification.merchant) (\(classification.categoryName)) on \(accountDisplayName)."
        return .result(value: summaryMessage, dialog: "\(summaryMessage)")
    }
}
