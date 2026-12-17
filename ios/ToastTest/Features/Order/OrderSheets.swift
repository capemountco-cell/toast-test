import SwiftUI
import POSCore

/// Dining option, customer name, table, guests.
struct OrderOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var order: Order
    var onSave: (Order) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Dining Option") {
                    Picker("Dining Option", selection: $order.diningOption) {
                        ForEach(DiningOption.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("options.dining")
                }
                Section("Guest") {
                    TextField("Customer name", text: $order.customerName).accessibilityIdentifier("options.customer")
                    TextField("Table number", text: $order.tableName).keyboardType(.numbersAndPunctuation).accessibilityIdentifier("options.table")
                    Stepper("Guests: \(order.guestCount)", value: $order.guestCount, in: 1...40)
                }
            }
            .navigationTitle("Check #\(order.number)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        order.customerName = order.customerName.trimmingCharacters(in: .whitespaces)
                        order.tableName = order.tableName.trimmingCharacters(in: .whitespaces)
                        onSave(order)
                        dismiss()
                    }.accessibilityIdentifier("options.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

enum DiscountTarget: Identifiable, Hashable {
    case order
    case line(String)
    var id: String { switch self { case .order: return "order"; case let .line(id): return id } }
}

struct DiscountSheet: View {
    @Environment(\.dismiss) private var dismiss
    var target: DiscountTarget
    var onApply: (Discount) -> Void
    @State private var name = "Manager Discount"
    @State private var isPercent = true
    @State private var percentText = "10"
    @State private var cents = 0

    static let presets: [(String, DiscountKind)] = [
        ("Employee Meal 50%", .percent(.percent(50))), ("Happy Hour 20%", .percent(.percent(20))),
        ("Loyalty 10%", .percent(.percent(10))), ("Comp 100%", .percent(.percent(100))), ("$1 Off", .amount(Money(cents: 100)))
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ForEach(Self.presets, id: \.0) { p in
                        Button(p.0) { apply(Discount(name: p.0.components(separatedBy: " ").dropLast().joined(separator: " "), kind: p.1)) }
                    }
                }
                Section("Custom") {
                    TextField("Name", text: $name)
                    Picker("Type", selection: $isPercent) { Text("Percent").tag(true); Text("Amount").tag(false) }.pickerStyle(.segmented)
                    if isPercent {
                        TextField("Percent", text: $percentText).keyboardType(.decimalPad)
                    } else {
                        Text(Money(cents: cents).display).font(Theme.Font.display).frame(maxWidth: .infinity)
                        AmountKeypad(cents: $cents, idPrefix: "disc")
                    }
                    Button("Apply Discount") {
                        if isPercent {
                            guard let r = Rate(parsing: percentText), r.thousandthsOfPercent > 0, r <= .percent(100) else { return }
                            apply(Discount(name: name, kind: .percent(r)))
                        } else {
                            guard cents > 0 else { return }
                            apply(Discount(name: name, kind: .amount(Money(cents: cents))))
                        }
                    }
                    .bold()
                }
            }
            .navigationTitle(target == .order ? "Discount Check" : "Discount Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    func apply(_ d: Discount) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { onApply(d) }
    }
}

struct NoteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var initial: String
    var onSave: (String) -> Void
    var body: some View {
        NavigationStack {
            Form {
                TextField("Special instructions", text: $initial, axis: .vertical).lineLimit(2...5)
                Section("Quick notes") {
                    ForEach(["Allergy: nuts", "Allergy: dairy", "On the side", "Extra hot", "Light ice", "Rush"], id: \.self) { q in
                        Button(q) { initial = initial.isEmpty ? q : initial + ", " + q }
                    }
                }
            }
            .navigationTitle("Special Request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { onSave(initial); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ReasonSheet: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    var reasons: [String]
    var onChoose: (String) -> Void
    @State private var custom = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Reason") {
                    ForEach(reasons, id: \.self) { r in
                        Button(r) { choose(r) }.accessibilityIdentifier("reason.\(r)")
                    }
                }
                Section("Other") {
                    TextField("Enter reason", text: $custom)
                    Button("Use This Reason") { choose(custom) }.disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    func choose(_ r: String) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { onChoose(r) }
    }
}

struct SplitCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    var order: Order
    var onSplit: (Set<String>) -> Void
    @State private var selected: Set<String> = []
    var body: some View {
        NavigationStack {
            List(order.activeLines) { line in
                Button {
                    if selected.contains(line.id) { selected.remove(line.id) } else { selected.insert(line.id) }
                } label: {
                    HStack {
                        Image(systemName: selected.contains(line.id) ? "checkmark.square.fill" : "square")
                        Text("\(line.quantity) \(line.name)")
                        Spacer()
                        Text(line.netTotal.display).monospacedDigit()
                    }
                }
                .foregroundStyle(Theme.Palette.textPrimary)
            }
            .navigationTitle("Move items to new check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split") { onSplit(selected); dismiss() }
                        .disabled(selected.isEmpty || selected.count >= order.activeLines.count)
                }
            }
        }
    }
}
