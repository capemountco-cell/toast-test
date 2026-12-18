# Toast POS screen reference (for the training replica)

These notes are my own summary of Toast's public support articles; each section links its source.
The app follows the same **workflow, screen layout and button order**, and uses the standard POS terms
staff will see on the job (Hold, Stay, Send, Pay, Timeclock, Go). That way trainees build the right
habits. The app has its own name, color scheme (orange accent) and mark. It does not use Toast's logo,
artwork, screenshots or help text.

Devices: **Toast Flex terminal** (landscape tablet) → the app's **iPad** layout. **Toast Go 2/3
handheld** (phone, portrait only) → the app's **iPhone** layout.

## 1. Passcode / login screen
Source: [Clock In and Out for Shifts and Breaks](https://support.toasttab.com/en/article/Clocking-In-and-Out-for-Shifts-and-Breaks)

- Dark background. The restaurant logo tile is on the left.
- "Enter your passcode" sits above a row of dots, with a line under it.
- 3×4 keypad: `1 2 3 / 4 5 6 / 7 8 9 / ⊗ 0 ⌫`.
- To the right of the keypad's lower rows are two buttons: **Timeclock** (grey, hourglass icon), and below it **Go** (blue, sign-in icon).
- Timeclock flow:
  1. Enter passcode, then **Timeclock**.
  2. Choose the job.
  3. **Clock In** (or **Start Break**, **End Break (n)**, **Clock Out**).
  4. **Done**.
- Errors: "Invalid Passcode", "Permission Denied" (shown when **Go** is pressed before clocking in).
- The overflow menu (⋮) holds **Resync All Data** and **Logout**.

## 2. Order screen: terminal (Quick Order / Table Order)
Source: [Manage Orders With Toast POS](https://support.toasttab.com/en/article/New-POS-Experience-Ordering-Screens),
[Start and Send an Order](https://support.toasttab.com/en/article/Starting-Sending-an-Order)

**Left pane: check details card**
- **Header:** `← Ch. #36`, then a table chip (`⊤ A5`) or **Set tab name** pill (person icon), then ⋮ (check overflow menu).
- **Check-detail rows:**
  - Quick Order: **Dining option** pill and **Schedule order** pill.
  - Table Order: **Tab name**, guest count (`2 guests`), server (`Mariana D`), **Svc charge**, **Split**, **Discount**.
- **Item rows:**
  - Quantity box, **Item name** (bold), unit price, line total.
  - Modifiers in grey on the lines below.
  - Rows are grouped under course/group headers (e.g. "Entree", "Drinks").
  - Sent items show `Sent 9:01 PM` under the group.
  - The selected row is highlighted.
- **Footer:**
  - Test-mode bar (red): `TEST MODE: PAYMENTS WILL NOT BE PROCESSED`.
  - **Hold**, **Stay**, **Send** (icons: pause, double chevron, paper plane).
  - `Subtotal:` and `Tax:` rows.
  - Bottom row: **Fast $$**, **Discount**, **Pay $20.33** (blue, wide). A **Print** button appears when a printer is connected.

**Right pane: menu**
- **Top bar (right-aligned):** **All checks**, **Switch user**, ⋮.
- **Search** field, with an **Open Item** (⊕) button next to it.
- **Menu buttons:** **Menus** row (`FOOD`, `DRINKS`…), then a divider, then **Groups** (`Appetizers`, `Salads`…), then a divider, then **Items**.
- Tiles are left-aligned and bottom-anchored, with no prices shown. They are colored by menu/group, and the selected tile has a thick outline.
- Item tiles can show a small stock-count badge.

**Item selected (tap an item that has modifiers, or tap a line on the check)**
- **Top row:** a `− [1] +` stepper, then **Details**, **Repeat**, **Remove** (or **Void** once sent), then **✓ Done** (blue).
- **Below the top row:**
  - The item name, large.
  - A row of modifier-group buttons (e.g. `Side Choice`, `Meat Temperature`), followed by item options: `Seat Number`, `Dining Option`, `Course`, `Split`, `Special Request`, `Discount Item`.
  - The options of the selected group appear below that (e.g. `Bacon` / `Side Salad`, `Mexican Slaw`, `Elote`, `Seasoned Rice`), with the chosen option outlined.
- Required groups must be satisfied before the item can be sent.

**Send / Stay / Hold**
Source: [Differences Between Send, Stay and Hold](https://support.toasttab.com/en/article/Differences-Between-the-Send-Stay-and-Hold-Buttons)
- **Send:** fires the items and leaves the order screen.
- **Stay:** fires the items and stays on the check.
- **Hold:** keeps items unfired.
- The buttons appear only once the check has items.

**Overflow (⋮) actions**
- **Switch user** and **All checks**.
- Check actions: **Split**, **Discount**, **Guest count**, **Server**, **Transfer to table**, **Change customer**, **Service charge**, **Tax exempt**, **Reprint kitchen tickets**, **Lookup check**, **Void order**.
- Device: **Device status**.
- The check overflow on the order screen shows: `Order #5` › **Dine In (Change)**, **Change customer**, **Schedule**, **Tax exempt**, **Void order**.

## 3. Order screen: Toast Go handheld
Source: [Manage Orders With Toast POS](https://support.toasttab.com/en/article/New-POS-Experience-Ordering-Screens)

- **Header:** `← #56`, table chip, **All checks** icon, ⋮.
- **Check-detail rows:**
  - **Tab name**, `5 guests`.
  - Server, **Svc charge**, **Split**, **Discount**.
- **Print** (outlined) and **Pay $286.88** (blue) are always in view.
- The item list follows. Sent items are tinted green.
- **"Add items" bottom sheet:**
  - Collapsible with a chevron. It holds **Search** and ⊕.
  - Menus grid, 4 columns, then a page dot, then a groups grid.
- **Hold / Stay / Send** are locked to the bottom of the screen.
- The header collapses as items are added.

## 4. Payment screen
Source: [Manage Payments With Toast POS](https://support.toasttab.com/en/article/New-POS-Managing-Payments),
[Take Payments on the POS](https://support.toasttab.com/en/article/Taking-Payments),
[Split Checks on the POS](https://support.toasttab.com/en/article/Splitting-Checks-by-Item-1492811097734)

**Left: check details**
- `Ch. #1`, server, `3 guests`.
- Items (yellow while unpaid), then `Sent 3:06 PM`.
- **PAYMENT** section: Subtotal, Tax, Total, **Balance due**.
- Applied payments, e.g. `Cash payment $20.00`, Tip `--`, Total.
- Bottom: **Receipt**, **Refund**, **Adjust** (enabled once paid), then **Done**.

**Middle**
- `Balance due: $33.18` as a large title.
- A **Balance due** box (e.g. `$33.18`) beside an **Amount tendered** field.
- Keypad `1–9`, `C 0 00 ⌫`, with a column of quick-cash buttons ($34, $35, $40), which are rounded up from the balance due.
- Bottom row: **Split evenly**, **Rewards**, **Service charge**.

**Right: payment types**
- **Card** (blue), **Cash**, **Gift card**, **House account**, **Text to Pay**, **Other payments**.
- Also shown: a saved-card button and **Customer credit** / **Comp card**.

**Cash flow**
1. Type the amount, then tap **Cash** (or tap **Cash** first).
2. If the check is paid in full, it closes and moves to the receipt screen.
3. If the amount is short, the check stays open with the remaining balance.
- **Fast $$** pays the exact balance in cash, straight from the order screen.

**Tip screen (guest-facing)**
- "Would you like to leave a tip?" with `Total: $15.00` below it.
- Three large percent buttons (highest first) showing the dollar amount under each percent.
- **Custom tip** and **No tip**.
- A "Sign here" line, a card agreement line, and **Continue**.

**Receipt screen (guest-facing)**
- "How would you like to receive your receipt?"
- **No receipt** (full width), then **Print**, **Text** and **Email**.
- On a handheld, **Print** leads to a "Thank you" screen showing "Receipt is being printed" and a **New order** button.

**Split Checks and Items**
- Header: `✕ Split Checks and Items`, with **Split evenly**, **Split by seat** and **✓ Done** on the right.
- Each check is a column with checkbox items and quantity boxes. A dashed **⊕ New check** column and a **Look up check** column follow.

## 5. All checks (Order Manager / Payment Terminal)
Source: [Manage Payments With Toast POS](https://support.toasttab.com/en/article/New-POS-Managing-Payments)

**Layout**
- The check-details pane is on the left, with **Update**, **Print** and **Pay $51.40** buttons.
- The top bar has **+ New order**, **Switch user** and ⋮.
- Tabs: **Open 25**, **Paid 11**, **Closed 33**.
- Next to the tabs: a grid/table view toggle, sort/filter, and search.

**Two-column cards**
- Each card shows `#1` and a dining badge (`DINE IN`, `T-OUT`).
- It also shows the guest/tab name, an items preview, the total, and `Started 6:25 • Server`.
- A blue stripe marks the logged-in server's own checks.

**Table view**
- Columns: Check, Type, Source, Guest/tab, Items, Due, Paid, Status.

**Handheld**
- Titled "Payment Terminal", with search, + and ⋮.
- The same Open/Paid/Closed tabs appear, with a single-column list.

## 6. Table Service
Source: [Manage Tables With Toast POS](https://support.toasttab.com/en/article/New-POS-Managing-Tables)

- Service-area tabs: `Main dining room`, `Bar`, `Patio`.
- Table tiles show guest count, timer, table number, spend and server initials.
- The left **Table Service** pane lists "My tables" and "Other tables", with a **Hide** button.
- Actions: **+ New order**, **All checks**, **Lookup check**, **Switch user**.

## 7. Shift review / clock out
Source: [Shift Review Overview](https://support.toasttab.com/en/article/Shift-Review-Overview)

- The left pane is the shift report:
  - **EMPLOYEE ACCOUNT**: Cash in hand, Non-cash tips, Owed to restaurant.
  - **TIPS & FEES EARNED**.
  - **MY GUEST REPORT**.
- The right pane lists the steps:
  1. **Close checks**
  2. **Reconcile cash & tips** ("You owe $9.39", with a **Pay $9.39** button)
  3. **Close cash drawer**
  4. **Clock out**

## 8. Printed receipt and kitchen ticket
Source: [Customize Receipts: Advanced](https://support.toasttab.com/en/article/Customizing-Receipts-Advanced-Configuration),
[Display Suggested Tip Amounts](https://support.toasttab.com/en/article/Receipts-Display-Suggested-Tip-Amounts),
[Add Details to Kitchen Tickets](https://support.toasttab.com/en/article/Adding-Due-Times-Ticket-Counts-and-Payment-Status-to-Kitchen-Tickets)

**Guest receipt** (monospaced, on 80 mm paper)
- Header: restaurant name/address, then a dashed rule.
- `Server: Mark V` + date; `Check #1` + time.
- Items with their prices, and modifiers indented on the next line.
- Discount lines, then `Subtotal`, `Tax`, **`Total`**.
- Payment table with the columns `Amount  Tip  Payment`, e.g. `CASH 21.77 ----- 21.77`.
- `Suggested Tip:` lines (`15%: (Tip $3.30 Total $24.34)`).
- `------ Check Closed 10:55 AM`.

**Kitchen ticket**
- Restaurant/server header, `*** 169 ***` (check number), dining option.
- `#1 @ Apr 11, 12:30 PM`, then dashed rules.
- `2   Large Cheese Pizza`, with modifiers indented below.
