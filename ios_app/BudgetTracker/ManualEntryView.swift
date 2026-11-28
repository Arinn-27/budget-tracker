import SwiftUI

struct ManualEntryView: View {
    @Binding var isPresented: Bool
    var editingTransaction: Transaction? = nil
    @ObservedObject var db = DatabaseManager.shared
    @AppStorage("selectedCurrencySymbol") private var currencySymbol: String = "$"
    
    @State private var merchant = ""
    @State private var subCategory = ""
    @State private var notes = ""
    @State private var amountString = ""
    @State private var selectedCategoryID: Int? = nil
    @State private var selectedAccountID: String? = nil
    @State private var fromAccountID: String? = nil
    @State private var toAccountID: String? = nil
    @State private var pairedOutflowUUID: String? = nil
    @State private var pairedInflowUUID: String? = nil
    @State private var date = Date()
    @State private var transactionType: TransactionType = .expense
    @State private var isRecurring: Bool = false
    @State private var recurringFrequency: RecurringFrequency = .monthly
    @State private var showingManageSubCategories = false
    @State private var showingRefundSheet = false
    @State private var activeAccountPickerTarget: AccountPickerTarget? = nil
    @State private var renamingSubCategoryTarget: String? = nil
    @State private var renamingSubCategoryText = ""
    
    enum AccountPickerTarget: String, Identifiable {
        case primary
        case transferFrom
        case transferTo
        var id: String { rawValue }
    }
    
    enum TransactionType: String, CaseIterable, Identifiable {
        case expense = "Expense"
        case income = "Income"
        case transfer = "Transfer"
        case refund = "Refund"
        var id: String { rawValue }
    }
    
    let presets = [5.0, 10.0, 25.0, 50.0, 100.0]
    
    private var isEditingPairedTransfer: Bool {
        pairedOutflowUUID != nil && pairedInflowUUID != nil
    }
    
    private var isEditingUnpairedTransfer: Bool {
        (editingTransaction?.isTransfer ?? false) && !isEditingPairedTransfer
    }
    
    private var isTransferMode: Bool {
        transactionType == .transfer
    }
    
    private var isSaveDisabled: Bool {
        guard let amt = Double(amountString), amt > 0 else { return true }
        if isTransferMode && !isEditingUnpairedTransfer {
            return fromAccountID == nil || toAccountID == nil || fromAccountID == toAccountID
        }
        return merchant.trimmingCharacters(in: .whitespaces).isEmpty
    }
    
    private var selectedCategoryName: String? {
        db.categories.first(where: { $0.id == selectedCategoryID })?.name
    }
    
    private var suggestedSubCategories: [String] {
        db.allKnownSubCategories(for: selectedCategoryName)
    }
    
    private var heroAmountLabel: String {
        switch transactionType {
        case .expense: return "OUTFLOW AMOUNT"
        case .income: return "INFLOW AMOUNT"
        case .transfer: return "TRANSFER AMOUNT"
        case .refund: return "REFUND INFLOW AMOUNT"
        }
    }
    
    private var heroAmountPrefix: String {
        switch transactionType {
        case .expense: return "-\(currencySymbol)"
        case .income, .refund: return "+\(currencySymbol)"
        case .transfer: return currencySymbol
        }
    }
    
    private var heroAmountColor: Color {
        switch transactionType {
        case .expense: return AppleTheme.accentRed
        case .income, .refund: return AppleTheme.accentGreen
        case .transfer: return AppleTheme.accentBlue
        }
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                AppleTheme.bgCanvas.ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        
                        // Transaction Type Picker (or Transfer badge when editing an existing transfer)
                        if editingTransaction?.isTransfer == true {
                            let isCardPay = (toAccountID.map { db.isLiability($0) } ?? false) ||
                                (editingTransaction?.subCategory == "Credit Card Payment")
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(isCardPay ? AppleTheme.accentGreen : AppleTheme.accentBlue)
                                        .frame(width: 30, height: 30)
                                    Image(systemName: isCardPay ? "creditcard.fill" : "arrow.left.arrow.right")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(isCardPay ? "Credit Card Payment" : "Transfer")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(.white)
                                    Text(isEditingPairedTransfer ? "Both source and destination accounts stay in sync" : "Transfer transaction")
                                        .font(.system(size: 11))
                                        .foregroundColor(AppleTheme.labelSecondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(AppleTheme.bgCard)
                            .clipShape(RoundedRectangle(cornerRadius: AppleTheme.compactCornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppleTheme.compactCornerRadius, style: .continuous)
                                    .stroke((isCardPay ? AppleTheme.accentGreen : AppleTheme.accentBlue).opacity(0.45), lineWidth: 1)
                            )
                            .padding(.horizontal, 20)
                            .padding(.top, 10)
                        } else {
                            Picker("Transaction Type", selection: $transactionType) {
                                ForEach(TransactionType.allCases) { type in
                                    Text(type.rawValue).tag(type)
                                }
                            }
                            .pickerStyle(SegmentedPickerStyle())
                            .padding(.horizontal, 20)
                            .padding(.top, 10)
                        }
                        
                        // Hero Amount Card (Apple Cash Style)
                        VStack(spacing: 8) {
                            Text(heroAmountLabel)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(AppleTheme.labelSecondary)
                                .kerning(0.8)
                            
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(heroAmountPrefix)
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                    .foregroundColor(heroAmountColor)
                                
                                TextField("0.00", text: $amountString)
                                    .font(.system(size: 44, weight: .heavy, design: .rounded))
                                    .foregroundColor(.white)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            
                            // Quick Preset Pills
                            HStack(spacing: 8) {
                                ForEach(presets, id: \.self) { p in
                                    Button(action: {
                                        #if os(iOS)
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        #endif
                                        let current = Double(amountString) ?? 0.0
                                        amountString = String(format: "%.0f", current + p)
                                    }) {
                                        Text("+\(currencySymbol)\(Int(p))")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(AppleTheme.labelPrimary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(AppleTheme.bgTertiary)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                            .padding(.top, 4)
                        }
                        .padding(20)
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                        
                        // Visual Account Card Carousel (Expense, Income, Refund, or Unpaired Transfer)
                        if !(isTransferMode && !isEditingUnpairedTransfer) {
                            InlineAccountCarouselView(
                                db: db,
                                selectedAccountID: $selectedAccountID,
                                title: isEditingUnpairedTransfer
                                    ? ((editingTransaction?.amount ?? 0) < 0 ? "TO ACCOUNT" : "FROM ACCOUNT")
                                    : "ACCOUNT",
                                categoryName: selectedCategoryName,
                                showRewardBadges: transactionType == .expense,
                                onOpenAllAccounts: {
                                    activeAccountPickerTarget = .primary
                                }
                            )
                        }
                        
                        // Details Bento Group
                        detailsBentoCard
                        
                        // Recurring Payment / Membership Card
                        VStack(spacing: 12) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(isRecurring ? AppleTheme.accentBlue : AppleTheme.bgTertiary)
                                        .frame(width: 32, height: 32)
                                    Image(systemName: "repeat")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(isRecurring ? .white : AppleTheme.labelSecondary)
                                }
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(transactionType == .transfer ? "Recurring Transfer" : (transactionType == .income ? "Recurring Income" : "Recurring Expense / Membership"))
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(.white)
                                    Text(isRecurring ? "\(recurringFrequency.rawValue) schedule active" : (transactionType == .transfer ? "Track as automatic or periodic transfer" : (transactionType == .income ? "Track as recurring salary, deposit, or dividend" : "Track as recurring subscription, bill, or membership")))
                                        .font(.system(size: 12))
                                        .foregroundColor(AppleTheme.labelSecondary)
                                }
                                
                                Spacer()
                                
                                Toggle("", isOn: $isRecurring)
                                    .labelsHidden()
                                    .tint(AppleTheme.accentBlue)
                            }
                            
                            if isRecurring {
                                Divider().background(Color.white.opacity(0.06))
                                
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("FREQUENCY")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(AppleTheme.labelSecondary)
                                        .kerning(0.8)
                                    
                                    HStack(spacing: 6) {
                                        ForEach(RecurringFrequency.allCases) { freq in
                                            let isSelected = recurringFrequency == freq
                                            Button(action: {
                                                #if os(iOS)
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                #endif
                                                recurringFrequency = freq
                                            }) {
                                                Text(freq.rawValue)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundColor(isSelected ? .white : AppleTheme.labelSecondary)
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 6)
                                                    .background(isSelected ? AppleTheme.accentBlue : AppleTheme.bgTertiary)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                    }
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(16)
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                .stroke(isRecurring ? AppleTheme.accentBlue.opacity(0.5) : AppleTheme.cardStrokeHairline, lineWidth: isRecurring ? 1 : 0.5)
                        )
                        .padding(.horizontal, 20)
                        
                        // Notes Section
                        VStack(alignment: .leading, spacing: 8) {
                            Text("NOTES & WHY YOU MADE THIS TRANSACTION")
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundColor(AppleTheme.labelSecondary)
                                .padding(.horizontal, 24)
                            
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 16))
                                    .foregroundColor(AppleTheme.accentOrange)
                                    .frame(width: 24)
                                    .padding(.top, 2)
                                
                                TextField("Add notes, context, who it was with, or receipt memo...", text: $notes, axis: .vertical)
                                    .lineLimit(2...5)
                                    .foregroundColor(.white)
                                    .font(.system(size: 14))
                            }
                            .padding(16)
                            .background(AppleTheme.bgCard)
                            .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                    .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                            )
                            .padding(.horizontal, 20)
                        }
                        
                        // Category Selector Grid (not applicable to transfers)
                        if !isTransferMode {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("CATEGORY")
                                    .font(.caption)
                                    .fontWeight(.bold)
                                    .foregroundColor(AppleTheme.labelSecondary)
                                    .padding(.horizontal, 24)
                                
                                let cols = [
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)
                                ]
                                
                                LazyVGrid(columns: cols, spacing: 10) {
                                    ForEach(db.categories) { cat in
                                        let isSelected = selectedCategoryID == cat.id
                                        let style = CategoryStyle.style(for: cat.name)
                                        
                                        Button(action: {
                                            #if os(iOS)
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            #endif
                                            selectedCategoryID = cat.id
                                        }) {
                                            VStack(spacing: 6) {
                                                ZStack {
                                                    Circle()
                                                        .fill(isSelected ? style.color : style.color.opacity(0.25))
                                                        .frame(width: 38, height: 38)
                                                    Image(systemName: style.icon)
                                                        .font(.system(size: 16, weight: .semibold))
                                                        .foregroundColor(isSelected ? .white : style.color)
                                                }
                                                
                                                Text(cat.name)
                                                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                                                    .foregroundColor(isSelected ? .white : AppleTheme.labelSecondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 10)
                                            .background(AppleTheme.bgCard)
                                            .clipShape(RoundedRectangle(cornerRadius: AppleTheme.compactCornerRadius, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: AppleTheme.compactCornerRadius, style: .continuous)
                                                    .stroke(isSelected ? style.color : AppleTheme.cardStrokeHairline, lineWidth: isSelected ? 1.5 : 0.5)
                                            )
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                        
                        // Submit Button
                        Button(action: saveTransaction) {
                            HStack {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.headline)
                                Text(editingTransaction != nil ? (isTransferMode ? "Update Transfer" : "Update Transaction") : (isTransferMode ? "Save Transfer" : "Save Transaction"))
                                    .font(.headline)
                                    .fontWeight(.bold)
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                LinearGradient(
                                    colors: [AppleTheme.accentBlue, AppleTheme.accentIndigo],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .clipShape(RoundedRectangle(cornerRadius: AppleTheme.buttonCornerRadius, style: .continuous))
                            .shadow(color: AppleTheme.accentBlue.opacity(0.35), radius: 10, x: 0, y: 5)
                        }
                        .disabled(isSaveDisabled)
                        .opacity(isSaveDisabled ? 0.5 : 1.0)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                        
                        // Refund Action / Status (if editing existing expense, never for transfers)
                        if let tx = editingTransaction, !tx.isRefund, !tx.isTransfer, tx.amount > 0 {
                            let remaining = db.remainingRefundableAmount(for: tx.uuid)
                            if remaining > 0.001 {
                                Button {
                                    showingRefundSheet = true
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "arrow.uturn.backward.circle.fill")
                                            .font(.system(size: 16, weight: .semibold))
                                        Text("Issue Refund (\(formatCurrencyWithCommas(remaining)) remaining)")
                                            .font(.system(size: 15, weight: .semibold))
                                    }
                                    .foregroundColor(AppleTheme.accentGreen)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(AppleTheme.accentGreen.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: AppleTheme.buttonCornerRadius, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: AppleTheme.buttonCornerRadius, style: .continuous)
                                            .stroke(AppleTheme.accentGreen.opacity(0.35), lineWidth: 1)
                                    )
                                }
                                .padding(.horizontal, 20)
                            } else if db.isFullyRefunded(uuid: tx.uuid) {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(AppleTheme.accentGreen)
                                    Text("This transaction is fully refunded (\(formatCurrencyWithCommas(db.refundedAmount(for: tx.uuid))))")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(AppleTheme.labelSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .padding(.horizontal, 16)
                                .background(AppleTheme.bgCard)
                                .clipShape(RoundedRectangle(cornerRadius: AppleTheme.buttonCornerRadius, style: .continuous))
                                .padding(.horizontal, 20)
                            }
                        }
                        
                        // Delete Button (if editing existing transaction)
                        if let tx = editingTransaction {
                            Button(role: .destructive) {
                                #if os(iOS)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                #endif
                                db.deleteTransaction(uuid: tx.uuid)
                                isPresented = false
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "trash.fill")
                                    Text(isTransferMode ? "Delete Transfer" : "Delete Transaction")
                                        .font(.subheadline)
                                        .fontWeight(.semibold)
                                }
                                .foregroundColor(AppleTheme.accentRed)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(AppleTheme.accentRed.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: AppleTheme.buttonCornerRadius, style: .continuous))
                            }
                            .padding(.horizontal, 20)
                        }
                        
                        Spacer(minLength: 40)
                    }
                }
            }
            .navigationTitle(editingTransaction != nil ? (isTransferMode ? "Edit Transfer" : "Edit Transaction") : (isTransferMode ? "New Transfer" : "New Transaction"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { isPresented = false }
                        .foregroundColor(AppleTheme.accentBlue)
                }
                if let tx = editingTransaction {
                    ToolbarItem(placement: .destructiveAction) {
                        Button(role: .destructive) {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            #endif
                            db.deleteTransaction(uuid: tx.uuid)
                            isPresented = false
                        } label: {
                            Image(systemName: "trash")
                                .foregroundColor(AppleTheme.accentRed)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingManageSubCategories) {
                ManageSubCategoriesSheetView(
                    db: db,
                    initialCategoryName: selectedCategoryName ?? "Grocery",
                    selectedSubCategory: $merchant
                )
            }
            .sheet(isPresented: $showingRefundSheet) {
                if let tx = editingTransaction {
                    RefundTransactionSheetView(db: db, originalTransaction: tx)
                }
            }
            .sheet(item: $activeAccountPickerTarget) { target in
                switch target {
                case .primary:
                    AccountPickerSheetView(
                        db: db,
                        selectedAccountID: $selectedAccountID,
                        title: "Select Account",
                        categoryName: selectedCategoryName,
                        isExpense: transactionType == .expense
                    )
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
                case .transferFrom:
                    AccountPickerSheetView(
                        db: db,
                        selectedAccountID: $fromAccountID,
                        title: "Transfer From",
                        isExpense: false,
                        excludedAccountID: toAccountID
                    )
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
                case .transferTo:
                    AccountPickerSheetView(
                        db: db,
                        selectedAccountID: $toAccountID,
                        title: "Transfer To",
                        isExpense: false,
                        excludedAccountID: fromAccountID
                    )
                    .presentationDetents([.fraction(0.72), .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .alert(
                "Rename Tag",
                isPresented: Binding(
                    get: { renamingSubCategoryTarget != nil },
                    set: { if !$0 { renamingSubCategoryTarget = nil } }
                )
            ) {
                TextField("Tag Name", text: $renamingSubCategoryText)
                Button("Save") {
                    if let old = renamingSubCategoryTarget {
                        let trimmed = renamingSubCategoryText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            if merchant.caseInsensitiveCompare(old) == .orderedSame {
                                merchant = trimmed
                            }
                            db.renameMerchant(oldName: old, newName: trimmed, for: selectedCategoryName)
                        }
                    }
                    renamingSubCategoryTarget = nil
                }
                Button("Cancel", role: .cancel) {
                    renamingSubCategoryTarget = nil
                }
            }
            .onAppear {
                if let tx = editingTransaction {
                    if tx.isTransfer {
                        transactionType = .transfer
                        if let legs = db.transferLegs(for: tx) {
                            pairedOutflowUUID = legs.outflow.uuid
                            pairedInflowUUID = legs.inflow.uuid
                            fromAccountID = legs.outflow.accountID
                            toAccountID = legs.inflow.accountID
                            amountString = String(format: "%.2f", abs(legs.outflow.amount))
                            date = legs.outflow.date
                            notes = legs.outflow.notes ?? legs.inflow.notes ?? ""
                            merchant = legs.outflow.merchant
                            subCategory = legs.outflow.subCategory ?? ""
                            isRecurring = legs.outflow.isRecurring || legs.inflow.isRecurring
                            if let rf = legs.outflow.recurringFrequency ?? legs.inflow.recurringFrequency,
                               let freq = RecurringFrequency(rawValue: rf) {
                                recurringFrequency = freq
                            }
                        } else {
                            merchant = tx.merchant
                            subCategory = tx.subCategory ?? ""
                            notes = tx.notes ?? ""
                            amountString = String(format: "%.2f", tx.displayAmount)
                            selectedCategoryID = tx.categoryID
                            selectedAccountID = tx.accountID
                            date = tx.date
                            isRecurring = tx.isRecurring
                            if let rf = tx.recurringFrequency, let freq = RecurringFrequency(rawValue: rf) {
                                recurringFrequency = freq
                            }
                        }
                    } else {
                        merchant = tx.merchant
                        subCategory = tx.subCategory ?? ""
                        notes = tx.notes ?? ""
                        amountString = String(format: "%.2f", tx.displayAmount)
                        selectedCategoryID = tx.categoryID
                        selectedAccountID = tx.accountID
                        date = tx.date
                        if tx.isRefund {
                            transactionType = .refund
                        } else {
                            transactionType = tx.isIncome ? .income : .expense
                        }
                        isRecurring = tx.isRecurring
                        if let rf = tx.recurringFrequency, let freq = RecurringFrequency(rawValue: rf) {
                            recurringFrequency = freq
                        }
                    }
                } else {
                    if selectedCategoryID == nil, let first = db.categories.first {
                        selectedCategoryID = first.id
                    }
                    if selectedAccountID == nil, let firstAcc = db.accounts.first {
                        selectedAccountID = firstAcc.id
                    }
                    if fromAccountID == nil, let firstAcc = db.accounts.first {
                        fromAccountID = firstAcc.id
                    }
                    if toAccountID == nil, let secondAcc = db.accounts.first(where: { $0.id != fromAccountID }) {
                        toAccountID = secondAcc.id
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    
    // MARK: - Subviews for Form
    
    @ViewBuilder
    private var detailsBentoCard: some View {
        VStack(spacing: 0) {
            if isTransferMode && !isEditingUnpairedTransfer {
                transferAccountsRows
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)
                dateRow
            } else {
                merchantRow
                Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)
                dateRow
            }
        }
        .background(AppleTheme.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
        )
        .padding(.horizontal, 20)
    }
    
    @ViewBuilder
    private func transferAccountChip(for accountID: String?) -> some View {
        if let id = accountID, let acc = db.accountsByID[id] {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(acc.institutionColor)
                        .frame(width: 24, height: 24)
                    Image(systemName: acc.iconName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                }
                VStack(alignment: .trailing, spacing: 1) {
                    Text(acc.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(formatCurrencyWithCommas(db.effectiveBalance(for: acc.id)))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundColor(AppleTheme.labelSecondary)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(AppleTheme.labelTertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppleTheme.bgTertiary)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            HStack(spacing: 6) {
                Text("Select Account")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppleTheme.accentBlue)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(AppleTheme.accentBlue)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppleTheme.accentBlue.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
    
    @ViewBuilder
    private var transferAccountsRows: some View {
        VStack(spacing: 0) {
            // From Account Row
            Button(action: { activeAccountPickerTarget = .transferFrom }) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(AppleTheme.accentRed)
                        .frame(width: 24)
                    
                    Text("From")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                    
                    Spacer()
                    
                    transferAccountChip(for: fromAccountID)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            // Divider with Swap button
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.leading, 52)
                
                Button(action: {
                    #if os(iOS)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    #endif
                    let temp = fromAccountID
                    fromAccountID = toAccountID
                    toAccountID = temp
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10, weight: .bold))
                        Text("Swap")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(AppleTheme.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppleTheme.accentBlue.opacity(0.14))
                    .clipShape(Capsule())
                }
                .padding(.trailing, 16)
            }
            
            // To Account Row
            Button(action: { activeAccountPickerTarget = .transferTo }) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(AppleTheme.accentGreen)
                        .frame(width: 24)
                    
                    Text("To")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.white)
                    
                    Spacer()
                    
                    transferAccountChip(for: toAccountID)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            if fromAccountID != nil && fromAccountID == toAccountID {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                    Text("From and To accounts must be different")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .foregroundColor(AppleTheme.accentOrange)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }
    
    @ViewBuilder
    private var merchantRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 16))
                    .foregroundColor(AppleTheme.accentIndigo)
                    .frame(width: 24)
                
                TextField("Tag name", text: $merchant)
                    .foregroundColor(.white)
                    .font(.system(size: 15))
                
                Button(action: { showingManageSubCategories = true }) {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Edit")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(AppleTheme.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AppleTheme.accentBlue.opacity(0.15))
                    .clipShape(Capsule())
                }
            }
            
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(suggestedSubCategories, id: \.self) { suggestion in
                        let active = merchant.caseInsensitiveCompare(suggestion) == .orderedSame
                        Button(action: {
                            #if os(iOS)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            #endif
                            merchant = active ? "" : suggestion
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "tag.fill")
                                    .font(.system(size: 9))
                                Text(suggestion)
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(active ? .white : AppleTheme.labelSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(active ? AppleTheme.accentBlue : AppleTheme.bgTertiary)
                            .clipShape(Capsule())
                        }
                        .contextMenu {
                            Button {
                                renamingSubCategoryTarget = suggestion
                                renamingSubCategoryText = suggestion
                            } label: {
                                Label("Rename Tag", systemImage: "pencil")
                            }
                            
                            Button(role: .destructive) {
                                if active { merchant = "" }
                                db.deleteMerchant(name: suggestion, for: selectedCategoryName)
                            } label: {
                                Label("Delete Tag", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    @ViewBuilder
    private var accountRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "creditcard.fill")
                .font(.system(size: 16))
                .foregroundColor(AppleTheme.accentBlue)
                .frame(width: 24)
            
            Text(isEditingUnpairedTransfer ? ((editingTransaction?.amount ?? 0) < 0 ? "To Account" : "From Account") : "Account")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white)
            
            Spacer()
            
            Picker("Account", selection: $selectedAccountID) {
                Text("Select Account").tag(nil as String?)
                ForEach(db.accounts) { acc in
                    Text("\(db.accountBreadcrumb(for: acc.id)) (\(formatCurrencyWithCommas(db.effectiveBalance(for: acc.id))))").tag(acc.id as String?)
                }
            }
            .pickerStyle(MenuPickerStyle())
            .tint(AppleTheme.labelSecondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
    
    @ViewBuilder
    private var dateRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 16))
                .foregroundColor(AppleTheme.accentOrange)
                .frame(width: 24)
            
            Text("Date")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white)
            
            Spacer()
            
            DatePicker("", selection: $date, displayedComponents: .date)
                .datePickerStyle(CompactDatePickerStyle())
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
    
    private func saveTransaction() {
        guard let amountVal = Double(amountString), amountVal > 0 else { return }
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if isTransferMode && !isEditingUnpairedTransfer {
            guard let fromID = fromAccountID, let toID = toAccountID, fromID != toID else { return }
            if let outUUID = pairedOutflowUUID, let inUUID = pairedInflowUUID {
                db.updateTransferPair(
                    outflowUUID: outUUID,
                    inflowUUID: inUUID,
                    fromAccountID: fromID,
                    toAccountID: toID,
                    amount: amountVal,
                    date: date,
                    notes: cleanNotes.isEmpty ? nil : cleanNotes,
                    isRecurring: isRecurring,
                    recurringFrequency: isRecurring ? recurringFrequency.rawValue : nil
                )
            } else {
                db.transferFunds(
                    fromId: fromID,
                    toId: toID,
                    amount: amountVal,
                    date: date,
                    notes: cleanNotes.isEmpty ? nil : cleanNotes,
                    isRecurring: isRecurring,
                    recurringFrequency: isRecurring ? recurringFrequency.rawValue : nil
                )
            }
            
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
            isPresented = false
            return
        }
        
        let merchantName = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !merchantName.isEmpty else { return }
        let cleanSub = subCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if isEditingUnpairedTransfer, let tx = editingTransaction {
            let signedAmount = tx.amount < 0 ? -abs(amountVal) : abs(amountVal)
            db.updateTransaction(
                uuid: tx.uuid,
                date: date,
                amount: signedAmount,
                categoryID: selectedCategoryID,
                merchant: merchantName,
                subCategory: cleanSub.isEmpty ? nil : cleanSub,
                notes: cleanNotes.isEmpty ? nil : cleanNotes,
                accountID: selectedAccountID,
                isRecurring: isRecurring,
                recurringFrequency: isRecurring ? recurringFrequency.rawValue : nil,
                source: "transfer"
            )
            
            #if os(iOS)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            #endif
            isPresented = false
            return
        }
        
        let finalAmount = transactionType == .expense ? amountVal : -amountVal
        let targetSource = transactionType == .refund ? "refund" : (editingTransaction?.source ?? "manual")
        
        if let tx = editingTransaction {
            db.updateTransaction(
                uuid: tx.uuid,
                date: date,
                amount: finalAmount,
                categoryID: selectedCategoryID,
                merchant: merchantName,
                subCategory: cleanSub.isEmpty ? nil : cleanSub,
                notes: cleanNotes.isEmpty ? nil : cleanNotes,
                accountID: selectedAccountID,
                isRecurring: isRecurring,
                recurringFrequency: isRecurring ? recurringFrequency.rawValue : nil,
                source: targetSource
            )
        } else {
            db.addTransaction(
                date: date,
                amount: finalAmount,
                categoryID: selectedCategoryID,
                merchant: merchantName,
                subCategory: cleanSub.isEmpty ? nil : cleanSub,
                notes: cleanNotes.isEmpty ? nil : cleanNotes,
                source: transactionType == .refund ? "refund" : "manual",
                accountID: selectedAccountID,
                isRecurring: isRecurring,
                recurringFrequency: isRecurring ? recurringFrequency.rawValue : nil
            )
        }
        
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        isPresented = false
    }
}

// MARK: - Manage Sub-Categories Sheet (Add, Rename/Edit, Delete Sub-Categories)
struct ManageSubCategoriesSheetView: View {
    @ObservedObject var db: DatabaseManager
    var initialCategoryName: String
    @Binding var selectedSubCategory: String
    
    @Environment(\.dismiss) private var dismiss
    @State private var categoryName: String = ""
    @State private var newSubCategoryName: String = ""
    @State private var renamingTarget: String? = nil
    @State private var renamingText: String = ""
    
    private var currentSubCategories: [String] {
        db.allKnownSubCategories(for: categoryName.isEmpty ? initialCategoryName : categoryName)
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                AppleTheme.bgCanvas.ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        // Category Picker Header
                        HStack {
                            Text("Category")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Picker("Category", selection: $categoryName) {
                                ForEach(db.categories) { cat in
                                    Text(cat.name).tag(cat.name)
                                }
                            }
                            .pickerStyle(.menu)
                            .tint(AppleTheme.accentBlue)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        
                        // Add New Tag Row
                        HStack(spacing: 10) {
                            Image(systemName: "tag.fill")
                                .foregroundColor(AppleTheme.accentIndigo)
                                .font(.system(size: 15))
                            
                            TextField("Add new tag...", text: $newSubCategoryName)
                                .foregroundColor(.white)
                                .font(.system(size: 15))
                                .onSubmit(addNewSubCategory)
                            
                            Button(action: addNewSubCategory) {
                                Text("Add")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(newSubCategoryName.trimmingCharacters(in: .whitespaces).isEmpty ? AppleTheme.bgTertiary : AppleTheme.accentBlue)
                                    .clipShape(Capsule())
                            }
                            .disabled(newSubCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                        
                        // Existing Tags List
                        VStack(alignment: .leading, spacing: 8) {
                            Text("SAVED TAGS (\(currentSubCategories.count))")
                                .font(.caption)
                                .fontWeight(.bold)
                                .foregroundColor(AppleTheme.labelSecondary)
                                .kerning(0.8)
                                .padding(.horizontal, 24)
                            
                            if currentSubCategories.isEmpty {
                                Text("No saved tags for this category yet. Add one above.")
                                    .font(.system(size: 14))
                                    .foregroundColor(AppleTheme.labelSecondary)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 8)
                            } else {
                                VStack(spacing: 0) {
                                    ForEach(Array(currentSubCategories.enumerated()), id: \.element) { index, item in
                                        HStack(spacing: 12) {
                                            Button(action: {
                                                selectedSubCategory = item
                                                dismiss()
                                            }) {
                                                HStack(spacing: 10) {
                                                    Image(systemName: selectedSubCategory.caseInsensitiveCompare(item) == .orderedSame ? "checkmark.circle.fill" : "tag.fill")
                                                        .foregroundColor(selectedSubCategory.caseInsensitiveCompare(item) == .orderedSame ? AppleTheme.accentBlue : AppleTheme.labelSecondary)
                                                        .font(.system(size: 15))
                                                    
                                                    Text(item)
                                                        .font(.system(size: 15, weight: .medium))
                                                        .foregroundColor(.white)
                                                    
                                                    Spacer()
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            
                                            // Rename Button
                                            Button(action: {
                                                renamingTarget = item
                                                renamingText = item
                                            }) {
                                                Image(systemName: "pencil")
                                                    .font(.system(size: 14, weight: .semibold))
                                                    .foregroundColor(AppleTheme.accentBlue)
                                                    .padding(8)
                                                    .background(AppleTheme.bgTertiary)
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(.plain)
                                            
                                            // Delete Button
                                            Button(action: {
                                                if selectedSubCategory.caseInsensitiveCompare(item) == .orderedSame {
                                                    selectedSubCategory = ""
                                                }
                                                let targetCat = categoryName.isEmpty ? initialCategoryName : categoryName
                                                db.deleteMerchant(name: item, for: targetCat)
                                            }) {
                                                Image(systemName: "trash.fill")
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundColor(AppleTheme.accentRed)
                                                    .padding(8)
                                                    .background(AppleTheme.bgTertiary)
                                                    .clipShape(Circle())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        
                                        if index < currentSubCategories.count - 1 {
                                            Divider().background(Color.white.opacity(0.06)).padding(.leading, 42)
                                        }
                                    }
                                }
                                .background(AppleTheme.bgCard)
                                .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                        .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                                )
                                .padding(.horizontal, 20)
                            }
                        }
                        
                        Spacer(minLength: 30)
                    }
                }
            }
            .navigationTitle("Edit Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(AppleTheme.accentBlue)
                }
            }
            .onAppear {
                categoryName = initialCategoryName
            }
            .alert(
                "Rename Tag",
                isPresented: Binding(
                    get: { renamingTarget != nil },
                    set: { if !$0 { renamingTarget = nil } }
                )
            ) {
                TextField("Tag Name", text: $renamingText)
                Button("Save") {
                    if let old = renamingTarget {
                        let trimmed = renamingText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let targetCat = categoryName.isEmpty ? initialCategoryName : categoryName
                        if !trimmed.isEmpty {
                            if selectedSubCategory.caseInsensitiveCompare(old) == .orderedSame {
                                selectedSubCategory = trimmed
                            }
                            db.renameMerchant(oldName: old, newName: trimmed, for: targetCat)
                        }
                    }
                    renamingTarget = nil
                }
                Button("Cancel", role: .cancel) {
                    renamingTarget = nil
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    
    private func addNewSubCategory() {
        let trimmed = newSubCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targetCat = categoryName.isEmpty ? initialCategoryName : categoryName
        db.addSubCategory(name: trimmed, for: targetCat)
        selectedSubCategory = trimmed
        newSubCategoryName = ""
    }
}

// MARK: - Refund Transaction Sheet View
struct RefundTransactionSheetView: View {
    @ObservedObject var db: DatabaseManager
    let originalTransaction: Transaction
    @Environment(\.dismiss) private var dismiss
    @AppStorage("selectedCurrencySymbol") private var currencySymbol: String = "$"
    
    @State private var isFullRefund: Bool = true
    @State private var customRefundAmount: String = ""
    @State private var selectedAccountID: String? = nil
    @State private var refundDate: Date = Date()
    @State private var notes: String = ""
    
    private var maxRefundable: Double {
        db.remainingRefundableAmount(for: originalTransaction.uuid)
    }
    
    private var effectiveRefundAmount: Double {
        if isFullRefund {
            return maxRefundable
        } else {
            let parsed = Double(customRefundAmount) ?? 0.0
            return max(0.0, min(parsed, maxRefundable))
        }
    }
    
    var body: some View {
        NavigationStack {
            ZStack {
                AppleTheme.bgCanvas.ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 20) {
                        // Original Transaction Summary Card
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ORIGINAL PURCHASE")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(AppleTheme.labelSecondary)
                                .kerning(0.8)
                            
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(originalTransaction.merchant)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(.white)
                                    Text(originalTransaction.date, style: .date)
                                        .font(.system(size: 12))
                                        .foregroundColor(AppleTheme.labelSecondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(formatCurrencyWithCommas(originalTransaction.amount))
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundColor(.white)
                                    Text("Refundable: \(formatCurrencyWithCommas(maxRefundable))")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(AppleTheme.accentGreen)
                                }
                            }
                        }
                        .padding(16)
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                        
                        // Refund Mode Selector (Full vs Partial)
                        Picker("Refund Type", selection: $isFullRefund) {
                            Text("Full (\(formatCurrencyWithCommas(maxRefundable)))").tag(true)
                            Text("Partial").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 20)
                        
                        // Amount input if partial
                        if !isFullRefund {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("REFUND AMOUNT")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(AppleTheme.labelSecondary)
                                    .kerning(0.8)
                                
                                HStack {
                                    Text(currencySymbol)
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundColor(AppleTheme.accentGreen)
                                    TextField("0.00", text: $customRefundAmount)
                                        .keyboardType(.decimalPad)
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundColor(.white)
                                }
                                
                                if let amt = Double(customRefundAmount), amt > maxRefundable {
                                    Text("Exceeds maximum refundable amount of \(formatCurrencyWithCommas(maxRefundable))")
                                        .font(.system(size: 11))
                                        .foregroundColor(AppleTheme.accentRed)
                                }
                            }
                            .padding(16)
                            .background(AppleTheme.bgCard)
                            .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                    .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                            )
                            .padding(.horizontal, 20)
                        }
                        
                        // Details: Account & Date
                        VStack(spacing: 0) {
                            // Target Account
                            HStack(spacing: 12) {
                                Image(systemName: "creditcard.fill")
                                    .font(.system(size: 16))
                                    .foregroundColor(AppleTheme.accentBlue)
                                    .frame(width: 24)
                                
                                Text("Refund To")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.white)
                                
                                Spacer()
                                
                                Picker("Refund To", selection: $selectedAccountID) {
                                    ForEach(db.accounts) { acc in
                                        Text("\(db.accountBreadcrumb(for: acc.id))").tag(acc.id as String?)
                                    }
                                }
                                .pickerStyle(MenuPickerStyle())
                                .tint(AppleTheme.labelSecondary)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            
                            Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)
                            
                            // Date
                            HStack(spacing: 12) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 16))
                                    .foregroundColor(AppleTheme.accentOrange)
                                    .frame(width: 24)
                                
                                Text("Date")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.white)
                                
                                Spacer()
                                
                                DatePicker("", selection: $refundDate, displayedComponents: .date)
                                    .datePickerStyle(CompactDatePickerStyle())
                                    .labelsHidden()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            
                            Divider().background(Color.white.opacity(0.06)).padding(.leading, 52)
                            
                            // Notes
                            HStack(spacing: 12) {
                                Image(systemName: "note.text")
                                    .font(.system(size: 16))
                                    .foregroundColor(AppleTheme.labelSecondary)
                                    .frame(width: 24)
                                
                                TextField("Reason / Notes (optional)", text: $notes)
                                    .foregroundColor(.white)
                                    .font(.system(size: 15))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                        .background(AppleTheme.bgCard)
                        .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous)
                                .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                        )
                        .padding(.horizontal, 20)
                        
                        // Confirm Refund Button
                        Button(action: executeRefund) {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                Text("Record Refund of \(formatCurrencyWithCommas(effectiveRefundAmount))")
                                    .font(.system(size: 16, weight: .bold))
                            }
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(effectiveRefundAmount > 0 ? AppleTheme.accentGreen : AppleTheme.bgTertiary)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(effectiveRefundAmount <= 0)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                    }
                    .padding(.vertical, 20)
                }
            }
            .navigationTitle("Record Refund")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(AppleTheme.accentBlue)
                }
            }
            .onAppear {
                selectedAccountID = originalTransaction.accountID ?? db.accounts.first?.id
                customRefundAmount = String(format: "%.2f", maxRefundable)
            }
        }
        .preferredColorScheme(.dark)
    }
    
    private func executeRefund() {
        guard effectiveRefundAmount > 0 else { return }
        db.recordRefund(
            originalTransaction: originalTransaction,
            refundAmount: effectiveRefundAmount,
            accountID: selectedAccountID,
            date: refundDate,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
        )
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
        dismiss()
    }
}

// MARK: - Visual Apple Wallet Account Card Tile
struct AccountCardTileView: View {
    let account: Account
    @ObservedObject var db: DatabaseManager
    let isSelected: Bool
    var categoryName: String? = nil
    var showRewardBadge: Bool = false
    var isBestRewardCard: Bool = false
    var compact: Bool = false
    
    private var parentName: String? {
        guard let pid = account.parentID, !pid.isEmpty else { return nil }
        return db.accountsByID[pid]?.name
    }
    
    private var subtitleText: String {
        if let parent = parentName, !parent.isEmpty {
            return parent
        }
        let inst = account.institution.trimmingCharacters(in: .whitespacesAndNewlines)
        return inst.isEmpty ? account.type.rawValue : inst
    }
    
    private var rewardBadge: (text: String, isBonus: Bool)? {
        guard showRewardBadge, account.type == .credit, let cat = categoryName, !cat.isEmpty else { return nil }
        let info = account.rewardInfo(for: cat)
        guard info.rate > 0 else { return nil }
        return (Account.formatRate(info.rate), info.isBonus)
    }
    
    var body: some View {
        let balance = db.effectiveBalance(for: account.id)
        
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            // Top Row: Icon + Reward Badge + Selection Checkmark
            HStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: compact ? 24 : 28, height: compact ? 24 : 28)
                    Image(systemName: account.iconName)
                        .font(.system(size: compact ? 11 : 13, weight: .semibold))
                        .foregroundColor(.white)
                }
                
                if let badge = rewardBadge {
                    HStack(spacing: 2) {
                        if badge.isBonus || isBestRewardCard {
                            Image(systemName: "sparkles")
                                .font(.system(size: 8, weight: .bold))
                        }
                        Text(badge.text)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(badge.isBonus ? Color.black : Color.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(badge.isBonus ? AppleTheme.accentYellow : Color.white.opacity(0.2))
                    .clipShape(Capsule())
                }
                
                Spacer(minLength: 2)
                
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: compact ? 16 : 18, weight: .bold))
                        .foregroundStyle(.white, AppleTheme.accentBlue)
                }
            }
            
            Spacer(minLength: 0)
            
            // Middle: Institution / Parent & Account Name
            VStack(alignment: .leading, spacing: 1) {
                Text(subtitleText.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.72))
                    .kerning(0.5)
                    .lineLimit(1)
                
                Text(account.name)
                    .font(.system(size: compact ? 13 : 14, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
            }
            
            // Bottom: Balance + Owed / Masked Last 4
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(formatCurrencyWithCommas(balance))
                    .font(.system(size: compact ? 13 : 15, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                
                Spacer(minLength: 2)
                
                if account.isLiability {
                    Text("Owed")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.7))
                } else if let num = account.accountNumber?.trimmingCharacters(in: .whitespacesAndNewlines), !num.isEmpty {
                    Text("••\(num.suffix(4))")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.65))
                }
            }
        }
        .padding(compact ? 11 : 13)
        .frame(height: compact ? 102 : 114)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                account.cardGradient
                LinearGradient(
                    colors: [Color.black.opacity(0.05), Color.black.opacity(0.35)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isSelected ? AppleTheme.accentBlue : Color.white.opacity(0.16),
                    lineWidth: isSelected ? 2 : 0.75
                )
        )
        .shadow(
            color: isSelected ? AppleTheme.accentBlue.opacity(0.35) : Color.black.opacity(0.3),
            radius: isSelected ? 8 : 5,
            x: 0,
            y: 3
        )
        .scaleEffect(isSelected ? 1.0 : 0.98)
        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isSelected)
    }
}

// MARK: - Inline Horizontal Apple Wallet Account Carousel (for ManualEntryView)
struct InlineAccountCarouselView: View {
    @ObservedObject var db: DatabaseManager
    @Binding var selectedAccountID: String?
    var title: String = "ACCOUNT"
    var categoryName: String? = nil
    var showRewardBadges: Bool = false
    var onOpenAllAccounts: () -> Void
    
    private var bestRewardAccountID: String? {
        guard showRewardBadges, let cat = categoryName, !cat.isEmpty else { return nil }
        var bestID: String? = nil
        var bestRate: Double = 0
        for acc in db.accounts where acc.type == .credit {
            let info = acc.rewardInfo(for: cat)
            if info.rate > bestRate {
                bestRate = info.rate
                bestID = acc.id
            }
        }
        return bestRate > 0 ? bestID : nil
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundColor(AppleTheme.labelSecondary)
                    .kerning(0.6)
                
                Spacer()
                
                if !db.accounts.isEmpty {
                    Button(action: onOpenAllAccounts) {
                        HStack(spacing: 4) {
                            Text("All Accounts (\(db.accounts.count))")
                                .font(.system(size: 12, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(AppleTheme.accentBlue)
                    }
                }
            }
            .padding(.horizontal, 24)
            
            if db.accounts.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "creditcard")
                        .foregroundColor(AppleTheme.labelSecondary)
                    Text("No accounts yet. Add an account in the Accounts tab.")
                        .font(.system(size: 13))
                        .foregroundColor(AppleTheme.labelSecondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppleTheme.bgCard)
                .clipShape(RoundedRectangle(cornerRadius: AppleTheme.cardCornerRadius, style: .continuous))
                .padding(.horizontal, 20)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(db.accounts) { acc in
                                let isSelected = selectedAccountID == acc.id
                                Button(action: {
                                    #if os(iOS)
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    #endif
                                    selectedAccountID = acc.id
                                }) {
                                    AccountCardTileView(
                                        account: acc,
                                        db: db,
                                        isSelected: isSelected,
                                        categoryName: categoryName,
                                        showRewardBadge: showRewardBadges,
                                        isBestRewardCard: acc.id == bestRewardAccountID,
                                        compact: true
                                    )
                                    .frame(width: 158)
                                }
                                .buttonStyle(.plain)
                                .id(acc.id)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 4)
                    }
                    .onAppear {
                        if let sel = selectedAccountID {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                                withAnimation(.easeOut(duration: 0.25)) {
                                    proxy.scrollTo(sel, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Full Apple Wallet Account Picker Sheet
struct AccountPickerSheetView: View {
    @ObservedObject var db: DatabaseManager
    @Binding var selectedAccountID: String?
    var title: String = "Select Account"
    var categoryName: String? = nil
    var isExpense: Bool = true
    var excludedAccountID: String? = nil
    
    @Environment(\.dismiss) private var dismiss
    @State private var searchText: String = ""
    @State private var selectedTypeFilter: AccountType? = nil
    
    private let sectionOrder: [AccountType] = [.debit, .credit, .savings, .investment]
    
    private var availableTypes: [AccountType] {
        sectionOrder.filter { type in
            db.accounts.contains(where: { $0.type == type })
        }
    }
    
    private var filteredAccounts: [Account] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return db.accounts.filter { acc in
            if let typeFilter = selectedTypeFilter, acc.type != typeFilter {
                return false
            }
            if !query.isEmpty {
                let matchesName = acc.name.lowercased().contains(query)
                let matchesInst = acc.institution.lowercased().contains(query)
                let matchesType = acc.type.rawValue.lowercased().contains(query)
                let matchesBreadcrumb = db.accountBreadcrumb(for: acc.id).lowercased().contains(query)
                if !(matchesName || matchesInst || matchesType || matchesBreadcrumb) {
                    return false
                }
            }
            return true
        }
    }
    
    private var groupedSections: [(type: AccountType, accounts: [Account])] {
        sectionOrder.compactMap { type in
            let list = filteredAccounts.filter { $0.type == type }
            return list.isEmpty ? nil : (type, list)
        }
    }
    
    private var bestRewardRecommendation: (account: Account, rate: Double, isBonus: Bool)? {
        guard isExpense, let cat = categoryName, !cat.isEmpty else { return nil }
        var best: (account: Account, rate: Double, isBonus: Bool)? = nil
        for acc in db.accounts where acc.type == .credit && acc.id != excludedAccountID {
            let info = acc.rewardInfo(for: cat)
            if info.rate > 0 {
                if let current = best {
                    if info.rate > current.rate {
                        best = (acc, info.rate, info.isBonus)
                    }
                } else {
                    best = (acc, info.rate, info.isBonus)
                }
            }
        }
        return best
    }
    
    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]
    
    var body: some View {
        NavigationStack {
            ZStack {
                AppleTheme.bgCanvas.ignoresSafeArea()
                
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        
                        // Search Bar (shown when user has 5+ accounts)
                        if db.accounts.count >= 5 {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundColor(AppleTheme.labelSecondary)
                                TextField("Search accounts or banks...", text: $searchText)
                                    .foregroundColor(.white)
                                    .font(.system(size: 14))
                                if !searchText.isEmpty {
                                    Button(action: { searchText = "" }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(AppleTheme.labelSecondary)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(AppleTheme.bgCard)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AppleTheme.cardStroke, lineWidth: 0.5)
                            )
                            .padding(.horizontal, 20)
                        }
                        
                        // Account Type Filter Pills (when multiple account types exist)
                        if availableTypes.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    filterChip(title: "All", icon: "square.grid.2x2.fill", isActive: selectedTypeFilter == nil) {
                                        selectedTypeFilter = nil
                                    }
                                    ForEach(availableTypes) { type in
                                        filterChip(title: type.rawValue, icon: type.defaultIcon, isActive: selectedTypeFilter == type) {
                                            selectedTypeFilter = (selectedTypeFilter == type) ? nil : type
                                        }
                                    }
                                }
                                .padding(.horizontal, 20)
                            }
                        }
                        
                        // Smart Reward Recommendation Banner (for credit card expenses)
                        if let rec = bestRewardRecommendation, let cat = categoryName, searchText.isEmpty, selectedTypeFilter == nil {
                            Button(action: {
                                selectAccount(rec.account.id)
                            }) {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(AppleTheme.accentYellow.opacity(0.2))
                                            .frame(width: 36, height: 36)
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundColor(AppleTheme.accentYellow)
                                    }
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("BEST FOR \(cat.uppercased())")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(AppleTheme.accentYellow)
                                            .kerning(0.6)
                                        Text("\(rec.account.name) earns \(Account.formatRate(rec.rate))")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                    
                                    Spacer()
                                    
                                    Text(selectedAccountID == rec.account.id ? "Selected" : "Use")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(selectedAccountID == rec.account.id ? AppleTheme.accentGreen : .black)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(selectedAccountID == rec.account.id ? AppleTheme.accentGreen.opacity(0.2) : AppleTheme.accentYellow)
                                        .clipShape(Capsule())
                                }
                                .padding(12)
                                .background(AppleTheme.bgCard)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(AppleTheme.accentYellow.opacity(0.35), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, 20)
                        }
                        
                        // Grouped Account Cards Grid
                        if groupedSections.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "creditcard.trianglebadge.exclamationmark")
                                    .font(.system(size: 32))
                                    .foregroundColor(AppleTheme.labelTertiary)
                                Text(db.accounts.isEmpty ? "No accounts configured yet" : "No matching accounts")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(AppleTheme.labelSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                        } else {
                            ForEach(groupedSections, id: \.type) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 6) {
                                        Image(systemName: section.type.defaultIcon)
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(AppleTheme.labelSecondary)
                                        Text(section.type.displaySectionTitle.uppercased())
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(AppleTheme.labelSecondary)
                                            .kerning(0.7)
                                        Spacer()
                                        Text("\(section.accounts.count)")
                                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                                            .foregroundColor(AppleTheme.labelTertiary)
                                    }
                                    .padding(.horizontal, 22)
                                    
                                    LazyVGrid(columns: gridColumns, spacing: 12) {
                                        ForEach(section.accounts) { acc in
                                            let isExcluded = excludedAccountID == acc.id
                                            Button(action: {
                                                guard !isExcluded else { return }
                                                selectAccount(acc.id)
                                            }) {
                                                AccountCardTileView(
                                                    account: acc,
                                                    db: db,
                                                    isSelected: selectedAccountID == acc.id,
                                                    categoryName: categoryName,
                                                    showRewardBadge: isExpense,
                                                    isBestRewardCard: acc.id == bestRewardRecommendation?.account.id,
                                                    compact: false
                                                )
                                                .opacity(isExcluded ? 0.38 : 1.0)
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(isExcluded)
                                        }
                                    }
                                    .padding(.horizontal, 20)
                                }
                            }
                        }
                        
                        Spacer(minLength: 30)
                    }
                    .padding(.top, 12)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .foregroundColor(AppleTheme.accentBlue)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
    
    @ViewBuilder
    private func filterChip(title: String, icon: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            withAnimation(.easeInOut(duration: 0.18)) {
                action()
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(isActive ? .white : AppleTheme.labelSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(isActive ? AppleTheme.accentBlue : AppleTheme.bgCard)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(isActive ? AppleTheme.accentBlue : AppleTheme.cardStroke, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }
    
    private func selectAccount(_ id: String) {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        selectedAccountID = id
        dismiss()
    }
}

