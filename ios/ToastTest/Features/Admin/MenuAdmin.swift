import SwiftUI
import PhotosUI
import POSCore

/// Text field bound to an exact Money value (parsed without floating point).
struct MoneyField: View {
    var title: String
    @Binding var value: Money
    var allowNegative = false
    @State private var text = ""
    @State private var editing = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("0.00", text: $text, onEditingChanged: { began in
                editing = began
                if !began { commit() }
            })
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 120)
            .onSubmit(commit)
            .onChange(of: text) { _, _ in if let m = Money(parsing: text), allowNegative || !m.isNegative { value = m } }
        }
        .onAppear { text = value.decimalString }
        .onChange(of: value) { _, v in if !editing { text = v.decimalString } }
    }

    func commit() {
        if let m = Money(parsing: text), allowNegative || !m.isNegative { value = m }
        text = value.decimalString
    }
}

struct ColorPickerRow: View {
    @Binding var color: TileColor
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(TileColor.allCases, id: \.self) { c in
                    Circle().fill(Theme.color(c)).frame(width: 34, height: 34)
                        .overlay(Circle().stroke(Color.black, lineWidth: color == c ? 3 : 0))
                        .onTapGesture { color = c }
                        .accessibilityLabel(c.rawValue)
                }
            }
        }
    }
}

extension POSStore {
    func updateMenu(_ change: (inout MenuConfig) -> Void) {
        var m = menu
        change(&m)
        saveMenu(m, actor: currentEmployee?.name ?? "Manager")
    }
}

// MARK: Categories & items

struct CategoriesAdminView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: MenuCategory?

    var body: some View {
        List {
            ForEach(store.menu.topLevelCategoriesIncludingHidden) { c in
                NavigationLink { CategoryItemsView(categoryId: c.id) } label: { categoryRow(c) }
                    .swipeActions { Button("Edit") { editing = c }.tint(.blue) }
                ForEach(store.menu.categories.filter { $0.parentId == c.id }.sorted { $0.sortOrder < $1.sortOrder }) { sub in
                    NavigationLink { CategoryItemsView(categoryId: sub.id) } label: { categoryRow(sub).padding(.leading, 24) }
                        .swipeActions { Button("Edit") { editing = sub }.tint(.blue) }
                }
            }
            .onMove { from, to in
                store.updateMenu { m in
                    var top = m.topLevelCategoriesIncludingHidden
                    top.move(fromOffsets: from, toOffset: to)
                    for (i, c) in top.enumerated() { if let idx = m.categories.firstIndex(where: { $0.id == c.id }) { m.categories[idx].sortOrder = i } }
                }
            }
        }
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = MenuCategory(id: "", name: "", color: .orange, sortOrder: store.menu.categories.count) } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("category.add")
            }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(item: $editing) { c in CategoryEditor(category: c) }
    }

    func categoryRow(_ c: MenuCategory) -> some View {
        HStack {
            RoundedRectangle(cornerRadius: 4).fill(Theme.color(c.color)).frame(width: 20, height: 20)
            Text(c.name).foregroundStyle(c.isVisible ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
            if !c.isVisible { Text("Hidden").font(.caption).foregroundStyle(Theme.Palette.textSecondary) }
            Spacer()
            Text("\(store.menu.items(in: c.id).count) items").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
        }
    }
}

extension MenuConfig {
    var topLevelCategoriesIncludingHidden: [MenuCategory] {
        categories.filter { $0.parentId == nil }.sorted { ($0.sortOrder, $0.name) < ($1.sortOrder, $1.name) }
    }
}

struct CategoryEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var category: MenuCategory
    @State private var confirmDelete = false

    var isNew: Bool { category.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $category.name).accessibilityIdentifier("categoryEditor.name")
                ColorPickerRow(color: $category.color)
                Picker("Parent", selection: $category.parentId) {
                    Text("None (top level)").tag(String?.none)
                    ForEach(store.menu.topLevelCategoriesIncludingHidden.filter { $0.id != category.id }) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Size template", selection: $category.sizeTemplateId) {
                    Text("None / inherit").tag(String?.none)
                    ForEach(store.menu.sizeTemplates) { Text($0.name).tag(Optional($0.id)) }
                }
                Toggle("Visible on POS", isOn: $category.isVisible)
                if !isNew {
                    Button("Delete Category", role: .destructive) { confirmDelete = true }
                        .disabled(!store.menu.items(in: category.id).isEmpty || store.menu.categories.contains { $0.parentId == category.id })
                }
            }
            .navigationTitle(isNew ? "New Category" : "Edit Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var c = category
                        if c.id.isEmpty { c.id = UUID().uuidString }
                        store.updateMenu { m in
                            if let i = m.categories.firstIndex(where: { $0.id == c.id }) { m.categories[i] = c } else { m.categories.append(c) }
                        }
                        dismiss()
                    }
                    .disabled(category.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("categoryEditor.save")
                }
            }
            .confirmationDialog("Delete \(category.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.updateMenu { m in m.categories.removeAll { $0.id == category.id } }
                    dismiss()
                }
            }
        }
    }
}

struct CategoryItemsView: View {
    @Environment(POSStore.self) private var store
    var categoryId: String
    @State private var editing: MenuItem?

    var body: some View {
        List {
            ForEach(store.menu.items(in: categoryId)) { item in
                Button { editing = item } label: {
                    HStack {
                        RoundedRectangle(cornerRadius: 4).fill(Theme.color(store.menu.color(for: item))).frame(width: 16, height: 16)
                        VStack(alignment: .leading) {
                            Text(item.name).foregroundStyle(item.isAvailable ? Theme.Palette.textPrimary : Theme.Palette.textSecondary)
                            Text([store.menu.sizeTemplate(for: item)?.name, store.menu.modifierGroups(for: item).isEmpty ? nil : "\(store.menu.modifierGroups(for: item).count) modifier groups", item.isAvailable ? nil : "86'd"]
                                    .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                        }
                        Spacer()
                        Text(item.basePrice.display).monospacedDigit().foregroundStyle(Theme.Palette.textPrimary)
                    }
                }
                .accessibilityIdentifier("adminItem.\(item.name)")
            }
            .onMove { from, to in
                store.updateMenu { m in
                    var list = m.items(in: categoryId)
                    list.move(fromOffsets: from, toOffset: to)
                    for (i, it) in list.enumerated() { if let idx = m.items.firstIndex(where: { $0.id == it.id }) { m.items[idx].sortOrder = i } }
                }
            }
            .onDelete { idx in
                let list = store.menu.items(in: categoryId)
                let ids = Set(idx.map { list[$0].id })
                store.updateMenu { m in m.items.removeAll { ids.contains($0.id) } }
            }
        }
        .navigationTitle(store.menu.category(categoryId)?.name ?? "Items")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = MenuItem(id: "", categoryId: categoryId, name: "", basePrice: .zero, sortOrder: store.menu.items(in: categoryId).count) } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("item.add")
            }
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
        }
        .sheet(item: $editing) { ItemEditor(item: $0) }
    }
}

struct ItemEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var item: MenuItem
    @State private var photo: PhotosPickerItem?
    @State private var useCategoryColor = true

    var isNew: Bool { item.id.isEmpty }

    var body: some View {
        let menu = store.menu
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Name", text: $item.name).accessibilityIdentifier("itemEditor.name")
                    TextField("Description", text: $item.itemDescription, axis: .vertical)
                    MoneyField(title: "Base price", value: $item.basePrice).accessibilityIdentifier("itemEditor.price")
                    Picker("Category", selection: $item.categoryId) {
                        ForEach(menu.categories) { Text($0.name).tag($0.id) }
                    }
                    Toggle("Available (uncheck to 86)", isOn: $item.isAvailable)
                    Toggle("Taxable", isOn: $item.isTaxable)
                }
                Section("Tile Color") {
                    Toggle("Use category color", isOn: $useCategoryColor)
                    if !useCategoryColor { ColorPickerRow(color: Binding(get: { item.color ?? .orange }, set: { item.color = $0 })) }
                }
                Section("Photo (optional)") {
                    if let d = item.imageData, let img = UIImage(data: d) {
                        Image(uiImage: img).resizable().scaledToFit().frame(height: 80)
                        Button("Remove Photo", role: .destructive) { item.imageData = nil }
                    }
                    PhotosPicker("Choose Photo", selection: $photo, matching: .images)
                }
                Section {
                    Toggle("Offer sizes", isOn: $item.usesSizes)
                    if item.usesSizes {
                        Picker("Size template", selection: $item.sizeTemplateId) {
                            Text("Inherit (category/global)").tag(String?.none)
                            ForEach(menu.sizeTemplates) { Text($0.name).tag(Optional($0.id)) }
                        }
                        if let t = menu.sizeTemplate(for: item) {
                            Picker("Default size", selection: $item.defaultSizeIdOverride) {
                                Text("Template default").tag(String?.none)
                                ForEach(t.sizes) { Text($0.displayName).tag(Optional($0.id)) }
                            }
                            ForEach(t.sizes) { size in
                                let templateUp = t.upcharge(for: size)
                                VStack(alignment: .leading) {
                                    Toggle("Override \(size.displayName) (template \(templateUp.display))", isOn: Binding(
                                        get: { item.sizeUpchargeOverrides[size.id] != nil },
                                        set: { item.sizeUpchargeOverrides[size.id] = $0 ? templateUp : nil }))
                                    if item.sizeUpchargeOverrides[size.id] != nil {
                                        MoneyField(title: "Upcharge", value: Binding(get: { item.sizeUpchargeOverrides[size.id] ?? .zero },
                                                                                     set: { item.sizeUpchargeOverrides[size.id] = $0 }))
                                    }
                                }
                            }
                        }
                    }
                } header: { Text("Sizes & Bump Pricing") } footer: {
                    Text("Item overrides beat the item template, which beats the category template, which beats the global template.")
                }
                Section("Modifier Groups (in order)") {
                    ForEach(item.modifierGroupIds, id: \.self) { gid in
                        Text(menu.group(gid)?.name ?? gid)
                    }
                    .onMove { item.modifierGroupIds.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { item.modifierGroupIds.remove(atOffsets: $0) }
                    Menu("Add Modifier Group") {
                        ForEach(menu.modifierGroups.filter { !item.modifierGroupIds.contains($0.id) }) { g in
                            Button("\(g.name) · \(g.ruleDescription)") { item.modifierGroupIds.append(g.id) }
                        }
                    }
                }
                if !isNew {
                    Section {
                        Button("Delete Item", role: .destructive) {
                            store.updateMenu { m in m.items.removeAll { $0.id == item.id } }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Item" : item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(item.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("itemEditor.save")
                }
            }
            .onAppear { useCategoryColor = item.color == nil }
            .onChange(of: useCategoryColor) { _, v in if v { item.color = nil } else if item.color == nil { item.color = .orange } }
            .onChange(of: photo) { _, p in
                Task {
                    guard let data = try? await p?.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
                    let scale = min(1, 300 / max(img.size.width, img.size.height))
                    let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
                    item.imageData = UIGraphicsImageRenderer(size: size).jpegData(withCompressionQuality: 0.7) { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                }
            }
        }
    }

    func save() {
        var it = item
        if it.id.isEmpty { it.id = UUID().uuidString }
        it.name = it.name.trimmingCharacters(in: .whitespaces)
        store.updateMenu { m in
            if let i = m.items.firstIndex(where: { $0.id == it.id }) { m.items[i] = it } else { m.items.append(it) }
        }
        store.setMessage("\(it.name) saved", .success)
        dismiss()
    }
}

// MARK: Modifier groups

struct ModifierGroupsAdminView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: ModifierGroup?
    var body: some View {
        List {
            ForEach(store.menu.modifierGroups) { g in
                Button { editing = g } label: {
                    VStack(alignment: .leading) {
                        Text(g.name).foregroundStyle(Theme.Palette.textPrimary)
                        Text("\(g.ruleDescription) · \(g.options.count) options · \(g.kind.rawValue)")
                            .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
            }
        }
        .navigationTitle("Modifier Groups")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = ModifierGroup(id: "", name: "", options: []) } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { GroupEditor(group: $0) }
    }
}

struct GroupEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var group: ModifierGroup
    var isNew: Bool { group.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Group") {
                    TextField("Name (e.g. Milk)", text: $group.name)
                    Picker("Type", selection: $group.kind) {
                        Text("Standard").tag(ModifierGroupKind.standard)
                        Text("Substitution (SUB)").tag(ModifierGroupKind.substitution)
                        Text("Removal (NO)").tag(ModifierGroupKind.removal)
                    }
                    Stepper("Minimum: \(group.minSelections)\(group.minSelections > 0 ? " (required)" : " (optional)")", value: $group.minSelections, in: 0...20)
                    Stepper("Maximum: \(group.maxSelections == 0 ? "unlimited" : "\(group.maxSelections)")\(group.maxSelections == 1 ? " (single select)" : "")",
                            value: $group.maxSelections, in: 0...20)
                }
                Section("Options") {
                    ForEach($group.options) { $opt in
                        VStack(alignment: .leading) {
                            TextField("Option name", text: $opt.name)
                            MoneyField(title: "Price", value: $opt.price)
                            Toggle("Selected by default", isOn: $opt.isDefault)
                            Toggle("Available", isOn: $opt.isAvailable)
                            Menu("Nested groups: \(opt.nestedGroupIds.compactMap { store.menu.group($0)?.name }.joined(separator: ", ").ifEmpty("none"))") {
                                ForEach(store.menu.modifierGroups.filter { $0.id != group.id }) { g in
                                    Button {
                                        if let i = opt.nestedGroupIds.firstIndex(of: g.id) { opt.nestedGroupIds.remove(at: i) } else { opt.nestedGroupIds.append(g.id) }
                                    } label: {
                                        if opt.nestedGroupIds.contains(g.id) { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                                    }
                                }
                            }
                            .font(.caption)
                        }
                    }
                    .onDelete { group.options.remove(atOffsets: $0) }
                    .onMove { group.options.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add Option") { group.options.append(ModifierOption(name: "")) }
                }
                if !isNew {
                    let users = store.menu.items.filter { $0.modifierGroupIds.contains(group.id) }
                    Section {
                        Button("Delete Group", role: .destructive) {
                            store.updateMenu { m in
                                m.modifierGroups.removeAll { $0.id == group.id }
                                for i in m.items.indices { m.items[i].modifierGroupIds.removeAll { $0 == group.id } }
                                for gi in m.modifierGroups.indices { for oi in m.modifierGroups[gi].options.indices { m.modifierGroups[gi].options[oi].nestedGroupIds.removeAll { $0 == group.id } } }
                            }
                            dismiss()
                        }
                    } footer: { Text(users.isEmpty ? "Not used by any item." : "Used by \(users.count) item(s); deleting removes it from them.") }
                }
            }
            .navigationTitle(isNew ? "New Modifier Group" : group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var g = group
                        if g.id.isEmpty { g.id = UUID().uuidString }
                        g.options.removeAll { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }
                        if g.maxSelections != 0 && g.minSelections > g.maxSelections { g.maxSelections = g.minSelections }
                        store.updateMenu { m in
                            if let i = m.modifierGroups.firstIndex(where: { $0.id == g.id }) { m.modifierGroups[i] = g } else { m.modifierGroups.append(g) }
                        }
                        dismiss()
                    }
                    .disabled(group.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ToolbarItem(placement: .bottomBar) { EditButton() }
            }
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}

// MARK: Size templates

struct SizeTemplatesAdminView: View {
    @Environment(POSStore.self) private var store
    @State private var editing: SizeTemplate?
    var body: some View {
        List {
            Section {
                ForEach(store.menu.sizeTemplates) { t in
                    Button { editing = t } label: {
                        VStack(alignment: .leading) {
                            HStack {
                                Text(t.name).foregroundStyle(Theme.Palette.textPrimary)
                                if t.isGlobal { Text("GLOBAL").font(.caption2.bold()).foregroundStyle(Theme.Palette.accent) }
                            }
                            Text(t.sizes.map { "\($0.displayName) +\(t.upcharge(for: $0).display)" }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                    .accessibilityIdentifier("template.\(t.name)")
                }
            } footer: {
                Text("Templates apply to categories or items. Changing an upcharge never alters checks already rung in — prices are captured when ordered.")
            }
        }
        .navigationTitle("Sizes & Upcharges")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = SizeTemplate(id: "", name: "", sizes: [SizeOption(name: "Small", ounces: 12)]) } label: { Image(systemName: "plus") }
            }
        }
        .sheet(item: $editing) { TemplateEditor(template: $0) }
    }
}

struct TemplateEditor: View {
    @Environment(POSStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var template: SizeTemplate
    @State private var perOunce = false
    @State private var baseOz = 12
    @State private var perOzPrice = Money(cents: 10)

    var isNew: Bool { template.id.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Template") {
                    TextField("Name", text: $template.name).accessibilityIdentifier("templateEditor.name")
                    Toggle("Global default (applies to items with no other template)", isOn: $template.isGlobal)
                    Toggle("Price by the ounce", isOn: $perOunce)
                    if perOunce {
                        Stepper("Base size: \(baseOz) oz", value: $baseOz, in: 1...64)
                        MoneyField(title: "Price per extra oz", value: $perOzPrice)
                    }
                }
                Section("Sizes") {
                    ForEach($template.sizes) { $size in
                        VStack(alignment: .leading) {
                            HStack {
                                TextField("Size name", text: $size.name)
                                Button(template.defaultSizeId == size.id ? "Default" : "Make Default") { template.defaultSizeId = size.id }
                                    .font(.caption.bold())
                                    .foregroundStyle(template.defaultSizeId == size.id ? Theme.Palette.success : Theme.Palette.accent)
                                    .buttonStyle(.borderless)
                            }
                            Stepper("Ounces: \(size.ounces.map(String.init) ?? "none")", value: Binding(get: { size.ounces ?? 0 }, set: { size.ounces = $0 == 0 ? nil : $0 }), in: 0...128)
                            if perOunce {
                                Text("Upcharge: \(previewUpcharge(size).display)").font(.caption).foregroundStyle(Theme.Palette.textSecondary)
                            } else {
                                MoneyField(title: "Upcharge", value: $size.upcharge)
                                    .accessibilityIdentifier("templateEditor.upcharge.\(size.name)")
                            }
                        }
                    }
                    .onDelete { template.sizes.remove(atOffsets: $0) }
                    .onMove { template.sizes.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add Size") { template.sizes.append(SizeOption(name: "", ounces: (template.sizes.last?.ounces ?? 12) + 4)) }
                }
                if !isNew {
                    Section {
                        Button("Delete Template", role: .destructive) {
                            store.updateMenu { m in
                                m.sizeTemplates.removeAll { $0.id == template.id }
                                for i in m.items.indices where m.items[i].sizeTemplateId == template.id { m.items[i].sizeTemplateId = nil }
                                for i in m.categories.indices where m.categories[i].sizeTemplateId == template.id { m.categories[i].sizeTemplateId = nil }
                            }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New Size Template" : template.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("templateEditor.save") }
                ToolbarItem(placement: .bottomBar) { EditButton() }
            }
            .onAppear {
                if case let .perOunce(b, c) = template.rule { perOunce = true; baseOz = b; perOzPrice = Money(cents: c) }
            }
        }
    }

    func previewUpcharge(_ s: SizeOption) -> Money {
        var t = template
        t.rule = .perOunce(baseOunces: baseOz, centsPerOunce: perOzPrice.cents)
        return t.upcharge(for: s)
    }

    func save() {
        var t = template
        t.sizes.removeAll { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !t.name.trimmingCharacters(in: .whitespaces).isEmpty, !t.sizes.isEmpty else {
            store.setMessage("Name the template and add at least one size.", .error)
            return
        }
        if t.id.isEmpty { t.id = UUID().uuidString }
        t.rule = perOunce ? .perOunce(baseOunces: baseOz, centsPerOunce: perOzPrice.cents) : .fixed
        if t.defaultSizeId == nil || !t.sizes.contains(where: { $0.id == t.defaultSizeId }) { t.defaultSizeId = t.sizes.first?.id }
        store.updateMenu { m in
            if t.isGlobal { for i in m.sizeTemplates.indices { m.sizeTemplates[i].isGlobal = false } }
            if let i = m.sizeTemplates.firstIndex(where: { $0.id == t.id }) { m.sizeTemplates[i] = t } else { m.sizeTemplates.append(t) }
        }
        store.setMessage("\(t.name) saved", .success)
        dismiss()
    }
}
