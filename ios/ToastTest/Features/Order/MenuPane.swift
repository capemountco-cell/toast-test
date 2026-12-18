import SwiftUI
import POSCore

/// Toast menu area: Search + Open Item, then Menus row, Groups row and Items grid, separated by dividers.
struct MenuPane: View {
    @Environment(POSStore.self) private var store
    @Environment(CheckController.self) private var check
    @Environment(\.pos) private var c
    var columns = 4
    var tileHeight: CGFloat = 64
    var showsSearchRow = true
    /// Toast Go: "⌄ Add items  [Search] ⊕" header that collapses the menu.
    var handheldExpanded: Binding<Bool>? = nil

    @State private var menuId: String?
    @State private var groupId: String?
    @State private var search = ""
    @State private var showOpenItem = false

    var body: some View {
        let menu = store.menu
        let menus = menu.topLevelCategories
        let selectedMenu = menus.first { $0.id == menuId } ?? menus.first
        let groups = selectedMenu.map { menu.subcategories(of: $0.id) } ?? []
        let selectedGroup = groups.first { $0.id == groupId } ?? groups.first
        let grid = Array(repeating: GridItem(.flexible(), spacing: 8), count: columns)

        VStack(spacing: 10) {
            if let handheldExpanded { handheldHeader(handheldExpanded) }
            else if showsSearchRow { searchRow }
            if handheldExpanded?.wrappedValue == false {
                EmptyView()
            } else if menus.isEmpty {
                EmptyStateView(systemImage: "menucard", title: "No menu yet", message: "A manager can build or import a menu in Back office → Menu.")
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        if search.trimmingCharacters(in: .whitespaces).isEmpty {
                            LazyVGrid(columns: grid, spacing: 8) {
                                ForEach(menus) { m in
                                    POSTile(title: m.name, fill: c.tileFill(m.color), selected: m.id == selectedMenu?.id, height: tileHeight) {
                                        menuId = m.id
                                        groupId = nil
                                    }
                                    .accessibilityIdentifier("menu.\(m.name)")
                                }
                            }
                            if !groups.isEmpty {
                                divider
                                LazyVGrid(columns: grid, spacing: 8) {
                                    ForEach(groups) { g in
                                        POSTile(title: g.name, fill: c.tileFill(g.color), selected: g.id == selectedGroup?.id, height: tileHeight) {
                                            groupId = g.id
                                        }
                                        .accessibilityIdentifier("group.\(g.name)")
                                    }
                                }
                            }
                            divider
                            itemGrid(items(menu: menu, menuCat: selectedMenu, group: selectedGroup), grid: grid)
                        } else {
                            itemGrid(searchResults(menu), grid: grid)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .accessibilityIdentifier("menu.scroll")
            }
        }
        .sheet(isPresented: $showOpenItem) { OpenItemSheet { name, price in check.addOpenItem(name: name, price: price, store: store) } }
    }

    var searchRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(c.textDim)
                TextField("Search", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(c.text)
                    .accessibilityIdentifier("menu.search")
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(c.textDim)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 46)
            .background(Capsule().fill(c.chip))
            Button { showOpenItem = true } label: {
                Label("Open Item", systemImage: "plus.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(c.text)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .background(Capsule().fill(c.chip))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.openItem")
        }
    }

    func handheldHeader(_ expanded: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Button { withAnimation(.snappy) { expanded.wrappedValue.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.up").font(.system(size: 14, weight: .semibold))
                    Text("Add items").font(.system(size: 17, weight: .semibold))
                }
                .foregroundStyle(c.text)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("addItems.toggle")
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(c.textDim)
                TextField("Search", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(c.text)
                    .frame(maxWidth: 110)
                    .accessibilityIdentifier("menu.search")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Capsule().fill(c.chip))
            Button { showOpenItem = true } label: {
                Image(systemName: "plus.circle").font(.system(size: 20)).foregroundStyle(c.primary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu.openItem")
        }
        .onChange(of: search) { _, s in if !s.isEmpty { expanded.wrappedValue = true } }
    }

    var divider: some View { Rectangle().fill(c.divider).frame(height: 1).padding(.vertical, 2) }

    func itemGrid(_ items: [MenuItem], grid: [GridItem]) -> some View {
        Group {
            if items.isEmpty {
                Text(search.isEmpty ? "No items in this group." : "No items match “\(search)”.")
                    .foregroundStyle(c.textDim)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                LazyVGrid(columns: grid, spacing: 8) {
                    ForEach(items) { item in
                        POSTile(title: item.name, fill: itemFill(item), badge: item.isAvailable ? nil : "86", disabled: !item.isAvailable, height: tileHeight) {
                            check.tap(item: item, store: store)
                        }
                    }
                }
            }
        }
    }

    /// Items use the neutral tile in light mode and their group color in dark mode, as on Toast terminals.
    func itemFill(_ item: MenuItem) -> Color {
        c.isDark ? c.tileFill(store.menu.color(for: item)) : c.tile
    }

    func items(menu: MenuConfig, menuCat: MenuCategory?, group: MenuCategory?) -> [MenuItem] {
        if let group { return menu.items(in: group.id) }
        guard let menuCat else { return [] }
        return menu.items(in: menuCat.id)
    }

    func searchResults(_ menu: MenuConfig) -> [MenuItem] {
        let term = search.trimmingCharacters(in: .whitespaces)
        return menu.items.filter { $0.name.localizedCaseInsensitiveContains(term) }.sorted { $0.name < $1.name }
    }
}

/// "Open Item": ring an item that is not on the menu with a name and price.
struct OpenItemSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onAdd: (String, Money) -> Void
    @State private var name = ""
    @State private var cents = 0

    var body: some View {
        NavigationStack {
            Form {
                TextField("Item name", text: $name).accessibilityIdentifier("openItem.name")
                Section("Price") {
                    Text(Money(cents: cents).display).font(Theme.Font.display).frame(maxWidth: .infinity)
                    AmountKeypad(cents: $cents, idPrefix: "openItem")
                }
            }
            .navigationTitle("Open Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { onAdd(name, Money(cents: cents)); dismiss() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("openItem.add")
                }
            }
        }
    }
}
