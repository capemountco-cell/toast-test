import Foundation

/// The default, fully editable demonstration menu. Stable ids keep tests and built-in scenarios deterministic.
public enum DemoData {
    static func opt(_ id: String, _ name: String, _ cents: Int = 0, def: Bool = false, nested: [String] = []) -> ModifierOption {
        ModifierOption(id: id, name: name, price: Money(cents: cents), isDefault: def, nestedGroupIds: nested)
    }

    public static let sizeTemplates: [SizeTemplate] = [
        SizeTemplate(id: "size.hot", name: "Hot Cup", sizes: [
            SizeOption(id: "size.hot.8", name: "8 oz", ounces: 8, upcharge: Money(cents: -0)),
            SizeOption(id: "size.hot.12", name: "12 oz", ounces: 12, upcharge: Money(cents: 50)),
            SizeOption(id: "size.hot.16", name: "16 oz", ounces: 16, upcharge: Money(cents: 100)),
            SizeOption(id: "size.hot.20", name: "20 oz", ounces: 20, upcharge: Money(cents: 150))
        ], defaultSizeId: "size.hot.12"),
        SizeTemplate(id: "size.iced", name: "Iced Cup", sizes: [
            SizeOption(id: "size.iced.12", name: "12 oz", ounces: 12, upcharge: .zero),
            SizeOption(id: "size.iced.16", name: "16 oz", ounces: 16, upcharge: Money(cents: 75)),
            SizeOption(id: "size.iced.20", name: "20 oz", ounces: 20, upcharge: Money(cents: 150)),
            SizeOption(id: "size.iced.24", name: "24 oz", ounces: 24, upcharge: Money(cents: 225))
        ], defaultSizeId: "size.iced.12"),
        SizeTemplate(id: "size.shots", name: "Espresso Shots", sizes: [
            SizeOption(id: "size.shots.solo", name: "Solo", upcharge: .zero),
            SizeOption(id: "size.shots.doppio", name: "Doppio", upcharge: Money(cents: 75)),
            SizeOption(id: "size.shots.triple", name: "Triple", upcharge: Money(cents: 150))
        ], defaultSizeId: "size.shots.doppio"),
        SizeTemplate(id: "size.nitro", name: "Nitro Tap", sizes: [
            SizeOption(id: "size.nitro.12", name: "12 oz", ounces: 12, upcharge: .zero),
            SizeOption(id: "size.nitro.16", name: "16 oz", ounces: 16, upcharge: Money(cents: 100))
        ], defaultSizeId: "size.nitro.12"),
        SizeTemplate(id: "size.refresher", name: "Refresher (per oz)", sizes: [
            SizeOption(id: "size.ref.16", name: "Regular", ounces: 16),
            SizeOption(id: "size.ref.24", name: "Large", ounces: 24),
            SizeOption(id: "size.ref.30", name: "Extra Large", ounces: 30)
        ], defaultSizeId: "size.ref.16", rule: .perOunce(baseOunces: 16, centsPerOunce: 12)),
        SizeTemplate(id: "size.beer", name: "Beer Pour", sizes: [
            SizeOption(id: "size.beer.10", name: "Half Pint", ounces: 10, upcharge: .zero),
            SizeOption(id: "size.beer.16", name: "Pint", ounces: 16, upcharge: Money(cents: 200)),
            SizeOption(id: "size.beer.22", name: "Tall", ounces: 22, upcharge: Money(cents: 400))
        ], defaultSizeId: "size.beer.16"),
        SizeTemplate(id: "size.wine", name: "Wine Pour", sizes: [
            SizeOption(id: "size.wine.6", name: "Glass", ounces: 6, upcharge: .zero),
            SizeOption(id: "size.wine.9", name: "Large Glass", ounces: 9, upcharge: Money(cents: 400)),
            SizeOption(id: "size.wine.25", name: "Bottle", ounces: 25, upcharge: Money(cents: 2800))
        ], defaultSizeId: "size.wine.6")
    ]

    public static let modifierGroups: [ModifierGroup] = [
        ModifierGroup(id: "mod.milk", name: "Milk", minSelections: 1, maxSelections: 1, options: [
            opt("mod.milk.whole", "Whole Milk", def: true), opt("mod.milk.2pct", "2% Milk"), opt("mod.milk.skim", "Skim Milk"),
            opt("mod.milk.oat", "Oat Milk", 75), opt("mod.milk.almond", "Almond Milk", 75), opt("mod.milk.soy", "Soy Milk", 60),
            opt("mod.milk.coconut", "Coconut Milk", 75), opt("mod.milk.breve", "Breve (Half & Half)", 50)
        ], kind: .substitution),
        ModifierGroup(id: "mod.syrup", name: "Syrup Flavor", minSelections: 0, maxSelections: 3, options: [
            opt("mod.syrup.vanilla", "Vanilla", 60), opt("mod.syrup.caramel", "Caramel", 60), opt("mod.syrup.hazelnut", "Hazelnut", 60),
            opt("mod.syrup.mocha", "Mocha", 75), opt("mod.syrup.sfvanilla", "SF Vanilla", 60), opt("mod.syrup.lavender", "Lavender", 75),
            opt("mod.syrup.pumpkin", "Pumpkin Spice", 85), opt("mod.syrup.brownsugar", "Brown Sugar", 60)
        ]),
        ModifierGroup(id: "mod.shots", name: "Espresso Shots", minSelections: 0, maxSelections: 1, options: [
            opt("mod.shots.extra", "Extra Espresso Shot", 100), opt("mod.shots.extra2", "2 Extra Shots", 200),
            opt("mod.shots.decaf", "Decaf"), opt("mod.shots.halfcaf", "Half Caf"), opt("mod.shots.blonde", "Blonde Roast")
        ]),
        ModifierGroup(id: "mod.temp", name: "Temperature", minSelections: 0, maxSelections: 1, options: [
            opt("mod.temp.kids", "Kids Temp"), opt("mod.temp.warm", "Warm"), opt("mod.temp.extrahot", "Extra Hot")
        ]),
        ModifierGroup(id: "mod.ice", name: "Ice", minSelections: 1, maxSelections: 1, options: [
            opt("mod.ice.regular", "Regular Ice", def: true), opt("mod.ice.light", "Light Ice"),
            opt("mod.ice.extra", "Extra Ice"), opt("mod.ice.none", "No Ice")
        ]),
        ModifierGroup(id: "mod.sweet", name: "Sweetness", minSelections: 1, maxSelections: 1, options: [
            opt("mod.sweet.none", "Unsweetened"), opt("mod.sweet.light", "Light Sweet"),
            opt("mod.sweet.regular", "Regular Sweet", def: true), opt("mod.sweet.extra", "Extra Sweet")
        ]),
        ModifierGroup(id: "mod.top", name: "Toppings", minSelections: 0, maxSelections: 0, options: [
            opt("mod.top.whip", "Whipped Cream", 50), opt("mod.top.caramel", "Caramel Drizzle", 50),
            opt("mod.top.cinnamon", "Cinnamon"), opt("mod.top.coldfoam", "Cold Foam", 125, nested: ["mod.foamflavor"])
        ]),
        ModifierGroup(id: "mod.foamflavor", name: "Cold Foam Flavor", minSelections: 1, maxSelections: 1, options: [
            opt("mod.foam.vanilla", "Vanilla Sweet Cream", def: true), opt("mod.foam.saltedcaramel", "Salted Caramel", 25),
            opt("mod.foam.brownsugar", "Brown Sugar", 25)
        ]),
        ModifierGroup(id: "mod.room", name: "Room", minSelections: 0, maxSelections: 1, options: [
            opt("mod.room.room", "Leave Room"), opt("mod.room.cream", "Add Cream"), opt("mod.room.oat", "Splash Oat Milk", 50)
        ]),
        ModifierGroup(id: "mod.matcha", name: "Matcha Grade", minSelections: 1, maxSelections: 1, options: [
            opt("mod.matcha.culinary", "Café Grade", def: true), opt("mod.matcha.ceremonial", "Ceremonial Grade", 150)
        ]),
        ModifierGroup(id: "mod.teatype", name: "Tea Choice", minSelections: 1, maxSelections: 1, options: [
            opt("mod.tea.english", "English Breakfast"), opt("mod.tea.earlgrey", "Earl Grey"), opt("mod.tea.green", "Jasmine Green"),
            opt("mod.tea.chamomile", "Chamomile"), opt("mod.tea.peppermint", "Peppermint")
        ]),
        ModifierGroup(id: "mod.cocktailprep", name: "Preparation", minSelections: 1, maxSelections: 1, options: [
            opt("mod.prep.rocks", "Rocks", def: true), opt("mod.prep.up", "Up"), opt("mod.prep.neat", "Neat"), opt("mod.prep.frozen", "Frozen", 100)
        ]),
        ModifierGroup(id: "mod.spirit", name: "Spirit Upgrade", minSelections: 0, maxSelections: 1, options: [
            opt("mod.spirit.premium", "Premium Spirit", 300), opt("mod.spirit.topshelf", "Top Shelf Spirit", 600),
            opt("mod.spirit.double", "Make it a Double", 500)
        ], kind: .substitution),
        ModifierGroup(id: "mod.rim", name: "Rim", minSelections: 0, maxSelections: 1, options: [
            opt("mod.rim.salt", "Salt Rim"), opt("mod.rim.sugar", "Sugar Rim"), opt("mod.rim.tajin", "Tajín Rim", 50)
        ]),
        ModifierGroup(id: "mod.bread", name: "Bread", minSelections: 1, maxSelections: 1, options: [
            opt("mod.bread.sourdough", "Sourdough", def: true), opt("mod.bread.wheat", "Wheat"),
            opt("mod.bread.croissant", "Croissant", 100), opt("mod.bread.gf", "Gluten-Free Bread", 200)
        ]),
        ModifierGroup(id: "mod.egg", name: "Egg Style", minSelections: 1, maxSelections: 1, options: [
            opt("mod.egg.scrambled", "Scrambled", def: true), opt("mod.egg.fried", "Fried"), opt("mod.egg.overeasy", "Over Easy"),
            opt("mod.egg.whites", "Egg Whites", 100)
        ]),
        ModifierGroup(id: "mod.add", name: "Add Ingredients", minSelections: 0, maxSelections: 0, options: [
            opt("mod.add.bacon", "Bacon", 200), opt("mod.add.avocado", "Avocado", 150), opt("mod.add.egg", "Add Egg", 125),
            opt("mod.add.cheese", "Add Cheese", 100, nested: ["mod.cheese"]), opt("mod.add.tomato", "Tomato", 50)
        ]),
        ModifierGroup(id: "mod.cheese", name: "Cheese Type", minSelections: 1, maxSelections: 1, options: [
            opt("mod.cheese.cheddar", "Cheddar", def: true), opt("mod.cheese.swiss", "Swiss"),
            opt("mod.cheese.pepperjack", "Pepper Jack"), opt("mod.cheese.vegan", "Vegan Cheese", 50)
        ]),
        ModifierGroup(id: "mod.remove", name: "Remove", minSelections: 0, maxSelections: 0, options: [
            opt("mod.remove.lettuce", "Lettuce"), opt("mod.remove.tomato", "Tomato"), opt("mod.remove.onion", "Onion"),
            opt("mod.remove.mayo", "Mayo"), opt("mod.remove.cheese", "Cheese")
        ], kind: .removal),
        ModifierGroup(id: "mod.side", name: "Side Substitution", minSelections: 0, maxSelections: 1, options: [
            opt("mod.side.salad", "Side Salad for Chips", 100), opt("mod.side.fruit", "Fruit Cup for Chips", 150),
            opt("mod.side.soup", "Cup of Soup for Chips", 250)
        ], kind: .substitution),
        ModifierGroup(id: "mod.warm", name: "Preparation", minSelections: 0, maxSelections: 1, options: [
            opt("mod.warm.warmed", "Warmed"), opt("mod.warm.butter", "Side of Butter", 50), opt("mod.warm.jam", "Side of Jam", 50)
        ])
    ]

    public static let categories: [MenuCategory] = [
        // Toast layout: Menus (top row) -> Groups (second row) -> Items.
        MenuCategory(id: "menu.coffee", name: "Coffee & Tea", color: .brown, sortOrder: 0),
        MenuCategory(id: "menu.bar", name: "Bar", color: .red, sortOrder: 1),
        MenuCategory(id: "cat.espresso", name: "Espresso", color: .brown, parentId: "menu.coffee", sortOrder: 0, sizeTemplateId: "size.shots"),
        MenuCategory(id: "cat.coffee", name: "Coffee", color: .orange, parentId: "menu.coffee", sortOrder: 1, sizeTemplateId: "size.hot"),
        MenuCategory(id: "cat.iced", name: "Iced Coffee", color: .blue, parentId: "menu.coffee", sortOrder: 2, sizeTemplateId: "size.iced"),
        MenuCategory(id: "cat.specialty", name: "Specialty Coffee", color: .purple, parentId: "menu.coffee", sortOrder: 3, sizeTemplateId: "size.hot"),
        MenuCategory(id: "cat.matcha", name: "Matcha", color: .green, parentId: "menu.coffee", sortOrder: 4, sizeTemplateId: "size.hot"),
        MenuCategory(id: "cat.tea", name: "Tea", color: .olive, parentId: "menu.coffee", sortOrder: 5, sizeTemplateId: "size.hot"),
        MenuCategory(id: "cat.refreshers", name: "Refreshers", color: .pink, parentId: "menu.coffee", sortOrder: 6, sizeTemplateId: "size.refresher"),
        MenuCategory(id: "cat.cocktails", name: "Cocktails", color: .indigo, parentId: "menu.bar", sortOrder: 0),
        MenuCategory(id: "cat.beer", name: "Beer", color: .orange, parentId: "menu.bar", sortOrder: 1, sizeTemplateId: "size.beer"),
        MenuCategory(id: "cat.wine", name: "Wine", color: .red, parentId: "menu.bar", sortOrder: 2, sizeTemplateId: "size.wine"),
        MenuCategory(id: "cat.food", name: "Food", color: .teal, sortOrder: 2),
        MenuCategory(id: "cat.food.breakfast", name: "Breakfast", color: .teal, parentId: "cat.food", sortOrder: 0),
        MenuCategory(id: "cat.food.pastry", name: "Pastries", color: .olive, parentId: "cat.food", sortOrder: 1),
        MenuCategory(id: "cat.food.sandwich", name: "Sandwiches", color: .slate, parentId: "cat.food", sortOrder: 2),
        MenuCategory(id: "cat.addons", name: "Add-ons", color: .gray, sortOrder: 3)
    ]

    static func item(_ id: String, _ cat: String, _ name: String, _ cents: Int, _ mods: [String] = [], template: String? = nil,
                     overrides: [String: Money] = [:], desc: String = "", sizes: Bool = true, sort: Int, taxable: Bool = true) -> MenuItem {
        MenuItem(id: id, categoryId: cat, name: name, itemDescription: desc, basePrice: Money(cents: cents), sortOrder: sort,
                 modifierGroupIds: mods, sizeTemplateId: template, sizeUpchargeOverrides: overrides, usesSizes: sizes, isTaxable: taxable)
    }

    static let latteMods = ["mod.milk", "mod.syrup", "mod.shots", "mod.temp", "mod.top"]
    static let icedMods = ["mod.milk", "mod.syrup", "mod.shots", "mod.ice", "mod.top"]

    public static let items: [MenuItem] = [
        item("item.espresso", "cat.espresso", "Espresso", 300, ["mod.shots"], sort: 0),
        item("item.macchiato", "cat.espresso", "Espresso Macchiato", 350, ["mod.milk", "mod.shots"], sort: 1),
        item("item.cortado", "cat.espresso", "Cortado", 400, ["mod.milk", "mod.shots"], sort: 2),
        item("item.americano", "cat.espresso", "Americano", 350, ["mod.shots", "mod.room", "mod.temp"], template: "size.hot", sort: 3),
        item("item.cappuccino", "cat.espresso", "Cappuccino", 475, latteMods, template: "size.hot", sort: 4),
        item("item.latte", "cat.espresso", "Latte", 500, latteMods, template: "size.hot", sort: 5),
        item("item.flatwhite", "cat.espresso", "Flat White", 500, ["mod.milk", "mod.shots", "mod.temp"], template: "size.hot", sort: 6),

        item("item.drip", "cat.coffee", "Drip Coffee", 275, ["mod.room", "mod.shots"], desc: "House blend", sort: 0),
        item("item.pourover", "cat.coffee", "Pour Over", 450, ["mod.room"], sort: 1),
        item("item.aulait", "cat.coffee", "Café au Lait", 375, ["mod.milk", "mod.syrup"], sort: 2),
        item("item.redeye", "cat.coffee", "Red Eye", 375, ["mod.shots", "mod.room"], sort: 3),

        item("item.icedlatte", "cat.iced", "Iced Latte", 525, icedMods, sort: 0),
        item("item.icedvanillalatte", "cat.iced", "Iced Vanilla Latte", 500, icedMods, desc: "Vanilla included", sort: 1),
        item("item.icedamericano", "cat.iced", "Iced Americano", 400, ["mod.shots", "mod.ice", "mod.room"], sort: 2),
        item("item.coldbrew", "cat.iced", "Cold Brew", 450, ["mod.ice", "mod.syrup", "mod.top", "mod.room"], sort: 3),
        item("item.nitro", "cat.iced", "Nitro Cold Brew", 525, ["mod.top"], template: "size.nitro", sort: 4),
        item("item.icedmocha", "cat.iced", "Iced Mocha", 575, icedMods, sort: 5),

        item("item.caramelmacchiato", "cat.specialty", "Caramel Macchiato", 575, latteMods, sort: 0),
        item("item.mocha", "cat.specialty", "Mocha", 550, latteMods, sort: 1),
        item("item.whitemocha", "cat.specialty", "White Mocha", 575, latteMods, sort: 2),
        item("item.pumpkin", "cat.specialty", "Pumpkin Spice Latte", 600, latteMods, sort: 3),
        item("item.lavender", "cat.specialty", "Lavender Oat Latte", 600, latteMods, sort: 4),
        item("item.icedcaramelmacchiato", "cat.specialty", "Iced Caramel Macchiato", 600, icedMods, template: "size.iced", sort: 5),

        item("item.matchalatte", "cat.matcha", "Matcha Latte", 550, ["mod.matcha", "mod.milk", "mod.syrup", "mod.temp"], sort: 0),
        item("item.icedmatcha", "cat.matcha", "Iced Matcha Latte", 575, ["mod.matcha", "mod.milk", "mod.syrup", "mod.ice", "mod.top"], template: "size.iced", sort: 1),
        item("item.strawberrymatcha", "cat.matcha", "Strawberry Matcha", 625, ["mod.matcha", "mod.milk", "mod.ice"], template: "size.iced", sort: 2),

        item("item.hottea", "cat.tea", "Hot Tea", 300, ["mod.teatype"], sort: 0),
        item("item.icedtea", "cat.tea", "Iced Black Tea", 325, ["mod.sweet", "mod.ice"], template: "size.iced", sort: 1),
        item("item.londonfog", "cat.tea", "London Fog", 500, ["mod.milk", "mod.syrup", "mod.temp"], sort: 2),
        item("item.chai", "cat.tea", "Chai Latte", 500, ["mod.milk", "mod.shots", "mod.temp", "mod.top"], sort: 3),

        item("item.dragonfruit", "cat.refreshers", "Strawberry Dragonfruit", 475, ["mod.ice", "mod.sweet"], sort: 0),
        item("item.mangopineapple", "cat.refreshers", "Mango Pineapple", 475, ["mod.ice", "mod.sweet"], sort: 1),
        item("item.lemonade", "cat.refreshers", "Lemonade", 350, ["mod.ice", "mod.sweet"], sort: 2),
        item("item.peachlemonade", "cat.refreshers", "Peach Green Tea Lemonade", 450, ["mod.ice", "mod.sweet"], sort: 3),

        item("item.oldfashioned", "cat.cocktails", "Old Fashioned", 1300, ["mod.cocktailprep", "mod.spirit"], sort: 0),
        item("item.margarita", "cat.cocktails", "Margarita", 1200, ["mod.cocktailprep", "mod.spirit", "mod.rim"], sort: 1),
        item("item.espressomartini", "cat.cocktails", "Espresso Martini", 1400, ["mod.spirit"], sort: 2),
        item("item.mojito", "cat.cocktails", "Mojito", 1200, ["mod.spirit", "mod.sweet"], sort: 3),
        item("item.negroni", "cat.cocktails", "Negroni", 1300, ["mod.cocktailprep"], sort: 4),

        item("item.lager", "cat.beer", "House Lager", 600, sort: 0),
        item("item.ipa", "cat.beer", "West Coast IPA", 750, sort: 1),
        item("item.stout", "cat.beer", "Oatmeal Stout", 750, sort: 2),
        item("item.sour", "cat.beer", "Seasonal Sour", 800, overrides: ["size.beer.22": Money(cents: 500)], sort: 3),

        item("item.housered", "cat.wine", "House Red", 1000, sort: 0),
        item("item.pinot", "cat.wine", "Pinot Noir", 1300, overrides: ["size.wine.25": Money(cents: 3600)], sort: 1),
        item("item.chardonnay", "cat.wine", "Chardonnay", 1100, sort: 2),
        item("item.sauvblanc", "cat.wine", "Sauvignon Blanc", 1100, sort: 3),
        item("item.prosecco", "cat.wine", "Prosecco", 1000, overrides: ["size.wine.25": Money(cents: 2600)], sort: 4),

        item("item.breakfastsandwich", "cat.food.breakfast", "Breakfast Sandwich", 750, ["mod.bread", "mod.egg", "mod.add", "mod.remove"], sort: 0),
        item("item.avotoast", "cat.food.breakfast", "Avocado Toast", 900, ["mod.bread", "mod.add"], sort: 1),
        item("item.oatmeal", "cat.food.breakfast", "Steel-Cut Oatmeal", 550, ["mod.milk"], sort: 2),
        item("item.croissant", "cat.food.pastry", "Butter Croissant", 375, ["mod.warm"], sort: 0),
        item("item.muffin", "cat.food.pastry", "Blueberry Muffin", 350, ["mod.warm"], sort: 1),
        item("item.cookie", "cat.food.pastry", "Chocolate Chip Cookie", 275, ["mod.warm"], sort: 2),
        item("item.turkeyclub", "cat.food.sandwich", "Turkey Club", 1150, ["mod.bread", "mod.add", "mod.remove", "mod.side"], sort: 0),
        item("item.caprese", "cat.food.sandwich", "Caprese Panini", 1050, ["mod.bread", "mod.remove", "mod.side"], sort: 1),
        item("item.grilledcheese", "cat.food.sandwich", "Grilled Cheese", 800, ["mod.bread", "mod.add", "mod.side"], sort: 2),

        item("item.addshot", "cat.addons", "Extra Shot", 100, sort: 0),
        item("item.addoat", "cat.addons", "Side of Oat Milk", 75, sort: 1),
        item("item.addwhip", "cat.addons", "Whipped Cream", 50, sort: 2),
        item("item.addfoam", "cat.addons", "Cold Foam", 125, sort: 3),
        item("item.beans", "cat.addons", "Whole Bean Coffee (12 oz bag)", 1600, sort: 4, taxable: false)
    ]

    public static var menu: MenuConfig {
        MenuConfig(categories: categories, items: items, modifierGroups: modifierGroups, sizeTemplates: sizeTemplates)
    }

    public static func employees() -> [Employee] {
        [Employee(id: "emp.manager", name: "Alex Manager", role: .manager, pin: "1234"),
         Employee(id: "emp.cashier", name: "Jordan Cashier", role: .cashier, pin: "1111"),
         Employee(id: "emp.trainee", name: "Sam Trainee", role: .trainee, pin: "0000")]
    }

    /// Builds an expectation from item id, size id, and options to toggle on top of the defaults.
    static func expect(_ menu: MenuConfig, _ itemId: String, size: String? = nil, toggles: [String] = [], qty: Int = 1) -> ExpectedLine? {
        guard let item = menu.item(itemId) else { return nil }
        var sel = ModifierEngine.defaultSelection(for: item, in: menu)
        if let size { sel.sizeId = size }
        for oid in toggles {
            for (g, _) in ModifierEngine.activeGroups(for: item, selection: sel, in: menu) {
                if let o = g.options.first(where: { $0.id == oid }) { ModifierEngine.toggle(option: o, in: g, selection: &sel, item: item, menu: menu); break }
            }
        }
        sel.quantity = qty
        return try? ExpectedLine.from(selection: sel, item: item, menu: menu)
    }

    public static func scenarios(for menu: MenuConfig = DemoData.menu) -> [TrainingScenario] {
        func lines(_ l: [ExpectedLine?]) -> [ExpectedLine] { l.compactMap { $0 } }
        return [
            TrainingScenario(id: "scn.first-latte", title: "First Latte", customerName: "Maya", customerScript: "Hi there!",
                             kind: .orderEntry, difficulty: .beginner, diningOption: .takeOut,
                             expectedLines: lines([expect(menu, "item.latte", size: "size.hot.16")]),
                             payment: ExpectedPayment(cashTendered: Money(dollars: 10)), isBuiltIn: true),
            TrainingScenario(id: "scn.iced-vanilla", title: "Iced Vanilla Upgrade", customerName: "Chris",
                             kind: .modifiers, difficulty: .beginner, diningOption: .takeOut,
                             expectedLines: lines([expect(menu, "item.icedvanillalatte", size: "size.iced.16", toggles: ["mod.milk.oat", "mod.shots.extra"])]),
                             payment: ExpectedPayment(cashTendered: Money(dollars: 20)), isBuiltIn: true),
            TrainingScenario(id: "scn.morning-rush", title: "Morning Rush", customerName: "Dana", customerScript: "Morning! I'm grabbing for the office.",
                             kind: .orderEntry, difficulty: .intermediate, diningOption: .takeOut,
                             expectedLines: lines([expect(menu, "item.drip", size: "size.hot.16", qty: 2),
                                                   expect(menu, "item.icedlatte", size: "size.iced.20", toggles: ["mod.milk.almond", "mod.syrup.caramel"]),
                                                   expect(menu, "item.croissant", toggles: ["mod.warm.warmed"])]),
                             payment: ExpectedPayment(method: .credit), isTimed: true, isBuiltIn: true),
            TrainingScenario(id: "scn.cold-foam", title: "Nested Modifiers", customerName: "Riley",
                             kind: .modifiers, difficulty: .intermediate, diningOption: .dineIn,
                             expectedLines: lines([expect(menu, "item.coldbrew", size: "size.iced.24", toggles: ["mod.ice.light", "mod.top.coldfoam", "mod.foam.saltedcaramel"])]),
                             payment: ExpectedPayment(cashTendered: Money(dollars: 10)), isBuiltIn: true),
            TrainingScenario(id: "scn.lunch-sub", title: "Lunch Substitutions", customerName: "Pat",
                             kind: .modifiers, difficulty: .advanced, diningOption: .dineIn,
                             expectedLines: lines([expect(menu, "item.turkeyclub", toggles: ["mod.bread.gf", "mod.remove.onion", "mod.side.fruit", "mod.add.cheese", "mod.cheese.swiss"]),
                                                   expect(menu, "item.icedtea", size: "size.iced.20", toggles: ["mod.sweet.none"])]),
                             payment: ExpectedPayment(cashTendered: Money(dollars: 50)), isTimed: true, isBuiltIn: true),
            TrainingScenario(id: "scn.bar-tab", title: "Bar Round", customerName: "Morgan",
                             kind: .orderEntry, difficulty: .intermediate, diningOption: .bar,
                             expectedLines: lines([expect(menu, "item.margarita", toggles: ["mod.rim.salt", "mod.spirit.premium"]),
                                                   expect(menu, "item.ipa", size: "size.beer.16", qty: 2),
                                                   expect(menu, "item.pinot", size: "size.wine.9")]),
                             payment: ExpectedPayment(method: .contactless), isBuiltIn: true),
            TrainingScenario(id: "scn.split", title: "Split It Two Ways", customerName: "Taylor & Jamie",
                             kind: .splitPayment, difficulty: .intermediate, diningOption: .dineIn,
                             expectedLines: lines([expect(menu, "item.avotoast", toggles: ["mod.add.egg"]), expect(menu, "item.cappuccino", size: "size.hot.12")]),
                             payment: ExpectedPayment(method: .credit, splitWays: 2), isBuiltIn: true),
            TrainingScenario(id: "scn.exact-change", title: "Odd Tender", customerName: "Lee",
                             kind: .cashHandling, difficulty: .advanced, diningOption: .takeOut,
                             expectedLines: lines([expect(menu, "item.mocha", size: "size.hot.20", toggles: ["mod.top.whip"]), expect(menu, "item.muffin")]),
                             payment: ExpectedPayment(cashTendered: Money(cents: 2005)), isTimed: true, isBuiltIn: true),
            TrainingScenario(id: "scn.fix-order", title: "Fix the Order", customerName: "Sky",
                             customerScript: "Sorry, the last cashier rang this wrong. I wanted",
                             kind: .orderCorrection, difficulty: .intermediate, diningOption: .takeOut,
                             expectedLines: lines([expect(menu, "item.latte", size: "size.hot.16", toggles: ["mod.milk.oat"]),
                                                   expect(menu, "item.cookie")]),
                             startingLines: lines([expect(menu, "item.latte", size: "size.hot.12"), expect(menu, "item.muffin")]),
                             payment: ExpectedPayment(method: .debit), isBuiltIn: true)
        ]
    }
}
