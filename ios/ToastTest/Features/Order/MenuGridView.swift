import SwiftUI
import POSCore

/// Menu groups across the top, optional subgroups, then a color-coded item grid.
struct MenuGridView: View {
    @Environment(POSStore.self) private var store
    var onItem: (MenuItem) -> Void
    @State private var categoryId: String?
    @State private var subcategoryId: String?
    @State private var search = ""

    var body: some View {
        let menu = store.menu
        let cats = menu.topLevelCategories
        let selected = categoryId.flatMap { id in cats.first { $0.id == id } } ?? cats.first
        let subs = selected.map { menu.subcategories(of: $0.id) } ?? []
        let activeSub = subcategoryId.flatMap { id in subs.first { $0.id == id } }

        VStack(spacing: 0) {
            if cats.isEmpty {
                EmptyStateView(systemImage: "menucard", title: "No menu yet", message: "A manager can add categories and items in Admin → Menu, or import a menu.")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(cats) { c in
                            categoryButton(c.name, color: Theme.color(c.color), selected: c.id == selected?.id) {
                                categoryId = c.id
                                subcategoryId = nil
                                search = ""
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.vertical, Theme.Space.s)
                }
                .background(Theme.Palette.surface)
                if !subs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Theme.Space.s) {
                            categoryButton("All \(selected?.name ?? "")", color: Theme.Palette.commandBar, selected: activeSub == nil) { subcategoryId = nil }
                            ForEach(subs) { s in
                                categoryButton(s.name, color: Theme.color(s.color), selected: s.id == activeSub?.id) { subcategoryId = s.id }
                            }
                        }
                        .padding(.horizontal, Theme.Space.m)
                        .padding(.bottom, Theme.Space.s)
                    }
                    .background(Theme.Palette.surface)
                }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.textSecondary)
                    TextField("Search menu", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("menu.search")
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.foregroundStyle(Theme.Palette.textSecondary) }
                }
                .padding(.horizontal, Theme.Space.m)
                .frame(minHeight: 40)
                .background(Theme.Palette.canvas)
                let items = visibleItems(menu: menu, category: selected, sub: activeSub, subs: subs)
                if items.isEmpty {
                    EmptyStateView(systemImage: "tray", title: "No items", message: search.isEmpty ? "This group has no items yet." : "No items match “\(search)”.")
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 200), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                            ForEach(items) { item in
                                MenuTile(title: item.name, subtitle: priceLabel(item, menu: menu), color: Theme.color(menu.color(for: item)),
                                         isDisabled: !item.isAvailable) { onItem(item) }
                            }
                        }
                        .padding(Theme.Space.m)
                    }
                }
            }
        }
    }

    func visibleItems(menu: MenuConfig, category: MenuCategory?, sub: MenuCategory?, subs: [MenuCategory]) -> [MenuItem] {
        let term = search.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty {
            return menu.items.filter { $0.name.localizedCaseInsensitiveContains(term) }.sorted { $0.name < $1.name }
        }
        if let sub { return menu.items(in: sub.id) }
        guard let category else { return [] }
        return menu.items(in: category.id) + subs.flatMap { menu.items(in: $0.id) }
    }

    func priceLabel(_ item: MenuItem, menu: MenuConfig) -> String {
        if !item.isAvailable { return "86'd" }
        if let sizes = menu.resolvedSizes(for: item), let first = sizes.sizes.first {
            return (item.basePrice + first.upcharge).display + (sizes.sizes.count > 1 ? "+" : "")
        }
        return item.basePrice.display
    }

    func categoryButton(_ title: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .padding(.horizontal, Theme.Space.m)
                .frame(minWidth: 96, minHeight: 48)
                .foregroundStyle(selected ? .white : color)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.tile).fill(selected ? color : color.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile).stroke(color, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("category.\(title)")
    }
}
