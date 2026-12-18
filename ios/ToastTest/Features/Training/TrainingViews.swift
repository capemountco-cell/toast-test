import SwiftUI
import POSCore

struct TrainingHubView: View {
    @Environment(POSStore.self) private var store
    @Environment(Navigator.self) private var nav
    @State private var showChangeDrill = false
    @State private var showRefundDrill = false
    @State private var resultDetail: TrainingResult?

    var myScenarios: [TrainingScenario] {
        guard let me = store.currentEmployee else { return store.scenarios }
        return store.scenarios.filter { $0.assignedEmployeeIds.isEmpty || $0.assignedEmployeeIds.contains(me.id) }
    }

    var myResults: [TrainingResult] { store.trainingResults.filter { $0.employeeId == store.currentEmployee?.id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                HStack(spacing: Theme.Space.m) {
                    modeCard(title: "Free Practice", subtitle: "Use the POS freely. Every check is simulated.", icon: "hand.tap", id: "training.free") {
                        store.guided = nil
                        nav.screen = .order
                    }
                    modeCard(title: "Change Drill", subtitle: "Count back change quickly and accurately.", icon: "dollarsign.arrow.circlepath", id: "training.change") {
                        showChangeDrill = true
                    }
                    modeCard(title: "Void & Refund Drill", subtitle: "Practice refunds on a sample closed check.", icon: "arrow.uturn.left.circle", id: "training.refund") {
                        showRefundDrill = true
                    }
                }
                SectionHeader(title: "Guided Training · Customer Orders")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                    ForEach(myScenarios) { s in
                        let issues = s.validate(against: store.menu)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(s.title).font(.headline)
                                Spacer()
                                badge(s.difficulty.label, color: s.difficulty == .advanced ? Theme.Palette.danger : (s.difficulty == .intermediate ? Theme.Palette.warning : Theme.Palette.success))
                                if s.isTimed { badge("Timed", color: Theme.Palette.commandBar) }
                            }
                            Text(s.kind.label).font(.caption.bold()).foregroundStyle(Theme.Palette.accent)
                            Text(s.spokenOrder).font(.subheadline).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                            if let best = store.trainingResults.filter({ $0.scenarioId == s.id && $0.employeeId == store.currentEmployee?.id }).map(\.accuracyPercent).max() {
                                Text("Your best: \(best)%").font(.caption.bold())
                            }
                            if !issues.isEmpty {
                                Text("Needs update: \(issues[0])").font(.caption).foregroundStyle(Theme.Palette.danger)
                            }
                            Button("Start") {
                                store.guided = POSStore.GuidedSession(scenario: s, startedAt: Date())
                                nav.screen = .order
                            }
                            .posButton(.primary, height: 48)
                            .disabled(!issues.isEmpty)
                            .accessibilityIdentifier("scenario.start.\(s.title)")
                        }
                        .padding(Theme.Space.m)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
                    }
                }
                SectionHeader(title: "My Performance")
                PerformanceSummaryView(results: myResults)
                ForEach(myResults.prefix(20)) { r in
                    Button { resultDetail = r } label: { ResultRow(result: r) }.foregroundStyle(Theme.Palette.textPrimary)
                }
            }
            .padding(Theme.Space.l)
        }
        .sheet(isPresented: $showChangeDrill) { ChangeDrillView() }
        .sheet(isPresented: $showRefundDrill) { RefundDrillView() }
        .sheet(item: $resultDetail) { TrainingResultView(result: $0) }
    }

    func modeCard(title: String, subtitle: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.title).foregroundStyle(Theme.Palette.accent)
                Text(title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .padding(Theme.Space.m)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(Theme.Palette.surface))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(color))
    }
}

struct PerformanceSummaryView: View {
    var results: [TrainingResult]
    var body: some View {
        let s = TrainingSummary.of(results)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
            cell("Exercises", "\(s.attempts)")
            cell("Passed", "\(s.passed)")
            cell("Avg Accuracy", "\(s.averageAccuracy)%")
            cell("Avg Time", "\(s.averageSeconds)s")
            cell("Mistakes", "\(s.totalMistakes)")
            cell("Cash Errors", "\(s.cashErrors)")
        }
    }
    func cell(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading) {
            Text(t).font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            Text(v).font(.title3.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.s)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.surface))
    }
}

struct ResultRow: View {
    var result: TrainingResult
    var body: some View {
        HStack {
            Image(systemName: result.passed ? "checkmark.seal.fill" : "xmark.seal").foregroundStyle(result.passed ? Theme.Palette.success : Theme.Palette.danger)
            VStack(alignment: .leading) {
                Text(result.scenarioTitle).font(.subheadline.bold())
                Text("\(result.employeeName) · \(result.kind.label) · \(result.completedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
            }
            Spacer()
            Text("\(result.accuracyPercent)%").font(.headline.monospacedDigit())
            Text("\(result.durationSeconds)s").font(.caption.monospacedDigit()).foregroundStyle(Theme.Palette.textSecondary)
        }
        .padding(Theme.Space.s)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.Palette.surface))
    }
}

struct TrainingResultView: View {
    @Environment(\.dismiss) private var dismiss
    var result: TrainingResult
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: result.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .font(.largeTitle).foregroundStyle(result.passed ? Theme.Palette.success : Theme.Palette.warning)
                        VStack(alignment: .leading) {
                            Text(result.passed ? "Passed" : "Keep Practicing").font(.title2.bold()).accessibilityIdentifier("result.status")
                            Text(result.scenarioTitle).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                    LabeledContent("Accuracy", value: "\(result.accuracyPercent)%")
                    LabeledContent("Time", value: "\(result.durationSeconds)s" + (result.timeLimitSeconds.map { " of \($0)s" } ?? ""))
                    LabeledContent("Incorrect selections", value: "\(result.incorrectSelections)")
                    LabeledContent("Cash-handling errors", value: "\(result.cashErrors)")
                }
                Section("Mistakes") {
                    if result.mistakes.isEmpty { Text("None — perfect ticket!") }
                    ForEach(result.mistakes) { m in Label(m.detail, systemImage: "xmark.circle").foregroundStyle(Theme.Palette.danger) }
                }
            }
            .navigationTitle("Training Result")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("result.done") } }
        }
    }
}

/// Count-back-change drill with deterministic, difficulty-scaled problems.
struct ChangeDrillView: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var difficulty: TrainingDifficulty = .beginner
    @State private var round = 0
    @State private var seedBase = UInt64(Date().timeIntervalSince1970)
    @State private var cents = 0
    @State private var correct = 0
    @State private var errors = 0
    @State private var feedback: String?
    @State private var startedAt = Date()
    let rounds = 5

    var exercise: ChangeExercise { ChangeExercise.generate(seed: seedBase &+ UInt64(round), difficulty: difficulty) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Space.l) {
                    Picker("Difficulty", selection: $difficulty) { ForEach(TrainingDifficulty.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                        .disabled(round > 0)
                    if round < rounds {
                        Text("Problem \(round + 1) of \(rounds)").font(.subheadline).foregroundStyle(Theme.Palette.textSecondary)
                        HStack(spacing: Theme.Space.xl) {
                            VStack { Text("Total").foregroundStyle(Theme.Palette.textSecondary); Text(exercise.total.display).font(.title.bold().monospacedDigit()) }
                            VStack { Text("Customer Gives").foregroundStyle(Theme.Palette.textSecondary); Text(exercise.tendered.display).font(.title.bold().monospacedDigit()) }
                        }
                        Text("Change: \(Money(cents: cents).display)").font(Theme.Font.display).accessibilityIdentifier("drill.answer")
                        AmountKeypad(cents: $cents, idPrefix: "drill").frame(maxWidth: 420)
                        Button("Check Answer") { check() }.posButton(.primary, height: 56).frame(maxWidth: 420)
                            .accessibilityIdentifier("drill.check")
                        if let feedback { Text(feedback).font(.headline).multilineTextAlignment(.center) }
                    } else {
                        Image(systemName: errors == 0 ? "star.circle.fill" : "checkmark.circle").font(.system(size: 60)).foregroundStyle(Theme.Palette.accent)
                        Text("\(correct) of \(rounds) correct").font(.title.bold())
                        Button("Practice Again") { restart() }.posButton(.primary).frame(maxWidth: 320)
                    }
                }
                .padding()
            }
            .navigationTitle("Change Drill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    func check() {
        let ex = exercise
        if ex.check(answer: Money(cents: cents)) {
            Haptics.success()
            correct += 1
            feedback = "Correct! \(CashMath.changeBreakdown(ex.correctChange).map { "\($0.1)×\($0.0.display)" }.joined(separator: " "))"
        } else {
            Haptics.error()
            errors += 1
            feedback = "Not quite — correct change is \(ex.correctChange.display)."
        }
        cents = 0
        round += 1
        if round == rounds, let emp = store.currentEmployee {
            let mistakes = (0..<errors).map { _ in TrainingMistake(category: .cashHandling, detail: "Incorrect change") }
            store.addTrainingResult(TrainingResult(scenarioId: nil, scenarioTitle: "Change Drill (\(difficulty.label))", employeeId: emp.id,
                                                   employeeName: emp.name, kind: .cashHandling, startedAt: startedAt, completedAt: Date(),
                                                   timeLimitSeconds: nil, accuracyPercent: correct * 100 / rounds, mistakes: mistakes,
                                                   incorrectSelections: 0, cashErrors: errors))
        }
    }

    func restart() {
        round = 0; correct = 0; errors = 0; feedback = nil; cents = 0
        seedBase = UInt64(Date().timeIntervalSince1970)
        startedAt = Date()
    }
}

/// Creates a sample closed check and asks the trainee to refund a specific item through the real Checks flow.
struct RefundDrillView: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var drillOrderId: String?
    @State private var targetLineId: String?
    @State private var startedAt = Date()
    @State private var showCheck = false
    @State private var outcome: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Space.l) {
                if let id = drillOrderId, let o = store.order(id: id), let line = o.lines.first(where: { $0.id == targetLineId }) {
                    let expected = OrderEngine.refundValue(forLines: [line.id], in: o)
                    Text("A guest returns their **\(line.name)** from check #\(o.number). Refund only that item to the original payment.")
                        .multilineTextAlignment(.center)
                    Text("Expected refund: hidden until you finish").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                    Button("Open Check #\(o.number)") { showCheck = true }.posButton(.primary, height: 56)
                    Button("Finish & Score") { score(o, expected: expected) }.posButton(.dark, height: 56)
                    if let outcome { Text(outcome).font(.headline).multilineTextAlignment(.center) }
                } else {
                    Text("This drill creates a sample closed training check in Checks, then you process a partial refund (manager approval applies as configured).")
                        .multilineTextAlignment(.center)
                    Button("Create Drill Check") { create() }.posButton(.primary, height: 56)
                }
            }
            .padding()
            .frame(maxWidth: 520)
            .navigationTitle("Void & Refund Drill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .sheet(isPresented: $showCheck) { if let id = drillOrderId { CheckDetailView(orderId: id) { _ in showCheck = false } } }
        }
    }

    func create() {
        let menu = store.menu
        let candidates = menu.items.filter { $0.isAvailable }
        guard candidates.count >= 2 else { store.setMessage("Menu needs at least two items.", .error); return }
        var o = store.newOrder(dining: .takeOut)
        o.customerName = "Drill Guest"
        for item in candidates.shuffled().prefix(2) {
            if let l = try? ModifierEngine.buildLine(item: item, selection: ModifierEngine.defaultSelection(for: item, in: menu), in: menu) {
                o.lines.append(l)
            } else if let first = candidates.first(where: { menu.modifierGroups(for: $0).isEmpty && menu.resolvedSizes(for: $0) == nil }),
                      let l = try? ModifierEngine.buildLine(item: first, selection: ItemSelection(menuItemId: first.id), in: menu) {
                o.lines.append(l)
            }
        }
        guard o.lines.count >= 2 else { store.setMessage("Could not build a drill check from this menu.", .error); return }
        _ = try? OrderEngine.record(Payment(method: .credit, amount: o.balanceDue, cardLast4: "4242", authCode: "SIMDRL"), on: &o)
        try? OrderEngine.close(&o)
        store.save(o)
        drillOrderId = o.id
        targetLineId = o.lines.last?.id
        startedAt = Date()
    }

    func score(_ o: Order, expected: Money) {
        guard let emp = store.currentEmployee else { return }
        let refunded = o.refundedTotal
        let ok = refunded == expected
        var mistakes: [TrainingMistake] = []
        if !ok { mistakes.append(TrainingMistake(category: .payment, detail: "Refunded \(refunded.display); expected \(expected.display)")) }
        store.addTrainingResult(TrainingResult(scenarioId: nil, scenarioTitle: "Refund Drill", employeeId: emp.id, employeeName: emp.name,
                                               kind: .voidRefund, startedAt: startedAt, completedAt: Date(), timeLimitSeconds: nil,
                                               accuracyPercent: ok ? 100 : (refunded.isPositive ? 50 : 0), mistakes: mistakes,
                                               incorrectSelections: 0, cashErrors: 0))
        outcome = ok ? "Correct! Refunded \(expected.display) including tax." : "Expected \(expected.display) (item + tax); refunded \(refunded.display)."
    }
}
