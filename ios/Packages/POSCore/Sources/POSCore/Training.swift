import Foundation

public enum TrainingDifficulty: String, Codable, CaseIterable, Sendable, Identifiable {
    case beginner, intermediate, advanced
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    /// Seconds allowed when the scenario is timed.
    public var timeLimit: Int {
        switch self {
        case .beginner: return 180
        case .intermediate: return 120
        case .advanced: return 75
        }
    }
}

public enum ExerciseKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case orderEntry, modifiers, cashHandling, orderCorrection, voidRefund, splitPayment
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .orderEntry: return "Order Entry"
        case .modifiers: return "Modifier Selection"
        case .cashHandling: return "Cash Handling"
        case .orderCorrection: return "Order Correction"
        case .voidRefund: return "Voids & Refunds"
        case .splitPayment: return "Split Payment"
        }
    }
}

/// What the trainee is expected to ring in.
public struct ExpectedLine: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var menuItemId: String
    public var itemName: String
    public var sizeId: String?
    public var sizeName: String?
    public var modifierOptionIds: [String]
    /// Names the customer actually says (non-default choices).
    public var modifierNames: [String]
    public var optionNamesById: [String: String]
    public var quantity: Int

    public init(id: String = UUID().uuidString, menuItemId: String, itemName: String, sizeId: String? = nil,
                sizeName: String? = nil, modifierOptionIds: [String] = [], modifierNames: [String] = [],
                optionNamesById: [String: String] = [:], quantity: Int = 1) {
        self.id = id; self.menuItemId = menuItemId; self.itemName = itemName; self.sizeId = sizeId
        self.sizeName = sizeName; self.modifierOptionIds = modifierOptionIds; self.modifierNames = modifierNames
        self.optionNamesById = optionNamesById; self.quantity = quantity
    }

    /// Captures a complete, valid selection (as made on the modifier screen) as an expectation.
    public static func from(selection: ItemSelection, item: MenuItem, menu: MenuConfig) throws -> ExpectedLine {
        let line = try ModifierEngine.buildLine(item: item, selection: selection, in: menu)
        let defaults = ModifierEngine.defaultSelection(for: item, in: menu)
        let spoken = line.modifiers.filter { !defaults.isSelected(group: $0.groupId, option: $0.optionId) }.map(\.displayName)
        let sizeSpoken = line.size.map { $0.displayName }
        return ExpectedLine(menuItemId: item.id, itemName: item.name, sizeId: line.size?.sizeId, sizeName: sizeSpoken,
                            modifierOptionIds: line.modifiers.map(\.optionId), modifierNames: spoken,
                            optionNamesById: Dictionary(line.modifiers.map { ($0.optionId, $0.displayName) }, uniquingKeysWith: { a, _ in a }),
                            quantity: selection.quantity)
    }

    /// Rebuilds a real order line for this expectation (used to pre-fill correction drills).
    public func makeLine(in menu: MenuConfig) throws -> OrderLine {
        guard let item = menu.item(menuItemId) else { throw POSError.lineNotFound }
        var sel = ItemSelection(menuItemId: item.id, sizeId: sizeId ?? menu.resolvedSizes(for: item)?.defaultSizeId, quantity: quantity)
        for oid in modifierOptionIds {
            if let g = menu.modifierGroups.first(where: { $0.options.contains { $0.id == oid } }) { sel.choices[g.id, default: []].append(oid) }
        }
        return try ModifierEngine.buildLine(item: item, selection: sel, in: menu)
    }

    /// How a customer would say it.
    public var spoken: String {
        var parts: [String] = []
        if quantity > 1 { parts.append("\(quantity)×") }
        if let s = sizeName { parts.append(s) }
        parts.append(itemName)
        var s = parts.joined(separator: " ")
        if !modifierNames.isEmpty { s += " with " + modifierNames.joined(separator: ", ") }
        return s
    }
}

public struct ExpectedPayment: Hashable, Codable, Sendable {
    /// Cash the customer hands over. nil when paying by card.
    public var cashTendered: Money?
    public var method: PaymentMethod
    /// For split-payment drills: number of even payments expected.
    public var splitWays: Int

    public init(cashTendered: Money? = nil, method: PaymentMethod = .cash, splitWays: Int = 1) {
        self.cashTendered = cashTendered; self.method = method; self.splitWays = splitWays
    }
}

public struct TrainingScenario: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var title: String
    public var customerName: String
    public var customerScript: String
    public var kind: ExerciseKind
    public var difficulty: TrainingDifficulty
    public var diningOption: DiningOption
    public var expectedLines: [ExpectedLine]
    /// Lines already on the check when the exercise starts (order-correction drills start with mistakes to fix).
    public var startingLines: [ExpectedLine]
    public var payment: ExpectedPayment
    public var isTimed: Bool
    public var isBuiltIn: Bool
    public var assignedEmployeeIds: [String]

    public init(id: String = UUID().uuidString, title: String, customerName: String, customerScript: String = "",
                kind: ExerciseKind = .orderEntry, difficulty: TrainingDifficulty = .beginner, diningOption: DiningOption = .takeOut,
                expectedLines: [ExpectedLine], startingLines: [ExpectedLine] = [], payment: ExpectedPayment = ExpectedPayment(),
                isTimed: Bool = false, isBuiltIn: Bool = false, assignedEmployeeIds: [String] = []) {
        self.startingLines = startingLines
        self.id = id; self.title = title; self.customerName = customerName; self.customerScript = customerScript
        self.kind = kind; self.difficulty = difficulty; self.diningOption = diningOption; self.expectedLines = expectedLines
        self.payment = payment; self.isTimed = isTimed; self.isBuiltIn = isBuiltIn; self.assignedEmployeeIds = assignedEmployeeIds
    }

    public var spokenOrder: String {
        let items = expectedLines.map(\.spoken)
        var s = customerScript.isEmpty ? "Hi! Can I get " : customerScript + " "
        s += items.count > 1 ? items.dropLast().joined(separator: ", ") + " and " + items.last! : (items.first ?? "")
        s += diningOption == .dineIn ? ", for here." : (diningOption == .takeOut ? ", to go." : ", at the bar.")
        if let c = payment.cashTendered { s += " Here's \(c.formatted())." }
        else if payment.method != .cash { s += " Paying with \(payment.method.label.lowercased())." }
        if payment.splitWays > 1 { s += " We'd like to split it \(payment.splitWays) ways." }
        return s
    }

    /// Checks that every expected item, size, and modifier still exists in the menu.
    public func validate(against menu: MenuConfig) -> [String] {
        var issues: [String] = []
        if expectedLines.isEmpty { issues.append("Scenario has no items") }
        for e in expectedLines {
            guard let item = menu.item(e.menuItemId) else { issues.append("Missing item: \(e.itemName)"); continue }
            if e.quantity < 1 { issues.append("\(e.itemName): quantity must be at least 1") }
            if let sid = e.sizeId, menu.resolvedSizes(for: item)?.sizes.contains(where: { $0.option.id == sid }) != true {
                issues.append("\(e.itemName): size \(e.sizeName ?? sid) no longer offered")
            }
            let allOptions = Set(menu.modifierGroups.flatMap { $0.options.map(\.id) })
            for oid in e.modifierOptionIds where !allOptions.contains(oid) {
                issues.append("\(e.itemName): modifier \(e.optionNamesById[oid] ?? oid) missing")
            }
            var sel = ItemSelection(menuItemId: item.id, sizeId: e.sizeId ?? menu.resolvedSizes(for: item)?.defaultSizeId, quantity: e.quantity)
            for oid in e.modifierOptionIds {
                if let g = menu.modifierGroups.first(where: { $0.options.contains { $0.id == oid } }) {
                    sel.choices[g.id, default: []].append(oid)
                }
            }
            if let issue = ModifierEngine.validate(item: item, selection: sel, in: menu).first {
                issues.append("\(e.itemName): expected selection is invalid (\(issue.message))")
            }
        }
        if let c = payment.cashTendered, !c.isPositive { issues.append("Cash tendered must be positive") }
        return issues
    }
}

public struct TrainingMistake: Hashable, Codable, Sendable, Identifiable {
    public enum Category: String, Codable, Sendable { case missingItem, extraItem, wrongSize, wrongModifier, wrongQuantity, wrongDiningOption, cashHandling, payment }
    public var id: String { category.rawValue + detail }
    public var category: Category
    public var detail: String
    public init(category: Category, detail: String) { self.category = category; self.detail = detail }
}

public struct TrainingResult: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var scenarioId: String?
    public var scenarioTitle: String
    public var employeeId: String
    public var employeeName: String
    public var kind: ExerciseKind
    public var startedAt: Date
    public var completedAt: Date
    public var durationSeconds: Int
    public var timeLimitSeconds: Int?
    public var accuracyPercent: Int
    public var mistakes: [TrainingMistake]
    public var incorrectSelections: Int
    public var cashErrors: Int
    public var passed: Bool

    public init(id: String = UUID().uuidString, scenarioId: String?, scenarioTitle: String, employeeId: String,
                employeeName: String, kind: ExerciseKind, startedAt: Date, completedAt: Date, timeLimitSeconds: Int?,
                accuracyPercent: Int, mistakes: [TrainingMistake], incorrectSelections: Int, cashErrors: Int) {
        self.id = id; self.scenarioId = scenarioId; self.scenarioTitle = scenarioTitle; self.employeeId = employeeId
        self.employeeName = employeeName; self.kind = kind; self.startedAt = startedAt; self.completedAt = completedAt
        self.durationSeconds = max(0, Int(completedAt.timeIntervalSince(startedAt)))
        self.timeLimitSeconds = timeLimitSeconds; self.accuracyPercent = accuracyPercent; self.mistakes = mistakes
        self.incorrectSelections = incorrectSelections; self.cashErrors = cashErrors
        let duration = max(0, Int(completedAt.timeIntervalSince(startedAt)))
        let inTime = timeLimitSeconds.map { duration <= $0 } ?? true
        self.passed = accuracyPercent >= 80 && inTime && cashErrors == 0
    }
}

public enum TrainingEvaluator {
    /// Compares a finished check to the scenario. Each expected attribute is a scoring point.
    public static func evaluate(order: Order, scenario: TrainingScenario, employee: Employee, startedAt: Date,
                                completedAt: Date, incorrectTaps: Int = 0, cashErrors: Int = 0) -> TrainingResult {
        var mistakes: [TrainingMistake] = []
        var points = 0, earned = 0
        var remaining = order.activeLines

        for e in scenario.expectedLines {
            points += 3 // item, size, modifiers
            points += 1 // quantity
            // Best match: same item, preferring same size & modifiers.
            let candidates = remaining.enumerated().filter { $0.element.menuItemId == e.menuItemId }
            guard !candidates.isEmpty else {
                mistakes.append(.init(category: .missingItem, detail: "Missing \(e.spoken)"))
                continue
            }
            func score(_ l: OrderLine) -> Int {
                (l.size?.sizeId == e.sizeId ? 2 : 0) + (Set(l.modifiers.map(\.optionId)) == Set(e.modifierOptionIds) ? 2 : 0) + (l.quantity == e.quantity ? 1 : 0)
            }
            let best = candidates.max { score($0.element) < score($1.element) }!
            let line = best.element
            remaining.remove(at: best.offset)
            earned += 1
            if e.sizeId == nil || line.size?.sizeId == e.sizeId { earned += 1 }
            else { mistakes.append(.init(category: .wrongSize, detail: "\(e.itemName): rang \(line.size?.displayName ?? "no size"), expected \(e.sizeName ?? "")")) }
            let got = Set(line.modifiers.map(\.optionId)), want = Set(e.modifierOptionIds)
            let missing = want.subtracting(got), extra = got.subtracting(want)
            if missing.isEmpty && extra.isEmpty { earned += 1 }
            else {
                var parts: [String] = []
                if !missing.isEmpty { parts.append("missing " + missing.map { e.optionNamesById[$0] ?? $0 }.sorted().joined(separator: ", ")) }
                if !extra.isEmpty {
                    let names = line.modifiers.filter { extra.contains($0.optionId) }.map(\.displayName)
                    parts.append("extra " + names.sorted().joined(separator: ", "))
                }
                mistakes.append(.init(category: .wrongModifier, detail: "\(e.itemName): " + parts.joined(separator: "; ")))
            }
            if line.quantity == e.quantity { earned += 1 }
            else { mistakes.append(.init(category: .wrongQuantity, detail: "\(e.itemName): quantity \(line.quantity), expected \(e.quantity)")) }
        }
        for extra in remaining {
            points += 1
            mistakes.append(.init(category: .extraItem, detail: "Extra item: \(extra.name)"))
        }
        points += 1
        if order.diningOption == scenario.diningOption { earned += 1 }
        else { mistakes.append(.init(category: .wrongDiningOption, detail: "Dining option \(order.diningOption.label), expected \(scenario.diningOption.label)")) }

        // Payment checks.
        points += 1
        var cashErr = cashErrors
        let approved = order.approvedPayments
        if let tendered = scenario.payment.cashTendered {
            if let cash = approved.first(where: { $0.method == .cash }), cash.tendered == tendered { earned += 1 }
            else {
                cashErr += 1
                mistakes.append(.init(category: .cashHandling, detail: "Cash tendered should be \(tendered.formatted())"))
            }
        } else if scenario.payment.splitWays > 1 {
            if approved.count == scenario.payment.splitWays { earned += 1 }
            else { mistakes.append(.init(category: .payment, detail: "Expected \(scenario.payment.splitWays) split payments, got \(approved.count)")) }
        } else {
            if approved.contains(where: { $0.method == scenario.payment.method }) { earned += 1 }
            else { mistakes.append(.init(category: .payment, detail: "Expected payment by \(scenario.payment.method.label)")) }
        }
        if order.status != .closed { mistakes.append(.init(category: .payment, detail: "Check was not closed")) }

        let accuracy = points == 0 ? 0 : Int(Rate.roundDiv(earned * 100, points))
        let penalty = min(accuracy, incorrectTaps * 2)
        return TrainingResult(scenarioId: scenario.id, scenarioTitle: scenario.title, employeeId: employee.id,
                              employeeName: employee.name, kind: scenario.kind, startedAt: startedAt, completedAt: completedAt,
                              timeLimitSeconds: scenario.isTimed ? scenario.difficulty.timeLimit : nil,
                              accuracyPercent: order.status == .closed ? accuracy - penalty : min(accuracy - penalty, 50),
                              mistakes: mistakes, incorrectSelections: incorrectTaps + mistakes.filter { [.wrongModifier, .wrongSize, .extraItem].contains($0.category) }.count,
                              cashErrors: cashErr)
    }
}

/// "Count back the change" drill.
public struct ChangeExercise: Hashable, Codable, Sendable, Identifiable {
    public var id: String
    public var total: Money
    public var tendered: Money
    public var correctChange: Money { tendered - total }

    public init(id: String = UUID().uuidString, total: Money, tendered: Money) {
        self.id = id; self.total = total; self.tendered = tendered
    }

    public func check(answer: Money) -> Bool { answer == correctChange }

    /// Deterministic generator: a seed always gives the same drill (handy for tests and fair comparisons).
    public static func generate(seed: UInt64, difficulty: TrainingDifficulty) -> ChangeExercise {
        var x = seed &* 6364136223846793005 &+ 1442695040888963407
        func next(_ n: Int) -> Int { x = x &* 6364136223846793005 &+ 1442695040888963407; return Int((x >> 33) % UInt64(n)) }
        let maxDollars: Int
        switch difficulty { case .beginner: maxDollars = 15; case .intermediate: maxDollars = 45; case .advanced: maxDollars = 95 }
        let total = Money(cents: 100 + next(maxDollars * 100))
        let options = CashMath.quickTenders(for: total).dropFirst()
        var tendered = options.isEmpty ? Money(dollars: 100) : Array(options)[next(options.count)]
        if difficulty == .advanced && next(2) == 0 {
            // "Odd" tenders, e.g. $20.25 on $14.25, to practice smarter change.
            tendered = tendered + Money(cents: total.cents % 100)
        }
        return ChangeExercise(total: total, tendered: tendered)
    }
}

public struct TrainingSummary: Hashable, Sendable {
    public var attempts: Int
    public var passed: Int
    public var averageAccuracy: Int
    public var averageSeconds: Int
    public var totalMistakes: Int
    public var cashErrors: Int
    public var byKind: [ExerciseKind: Int]

    public static func of(_ results: [TrainingResult]) -> TrainingSummary {
        let n = results.count
        var byKind: [ExerciseKind: Int] = [:]
        for r in results { byKind[r.kind, default: 0] += 1 }
        return TrainingSummary(attempts: n, passed: results.filter(\.passed).count,
                               averageAccuracy: n == 0 ? 0 : Rate.roundDiv(results.map(\.accuracyPercent).reduce(0, +), n),
                               averageSeconds: n == 0 ? 0 : Rate.roundDiv(results.map(\.durationSeconds).reduce(0, +), n),
                               totalMistakes: results.map(\.mistakes.count).reduce(0, +),
                               cashErrors: results.map(\.cashErrors).reduce(0, +), byKind: byKind)
    }
}
