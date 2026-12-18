# Zenith for iPhone

The monthly budget is the center of the app. Give each tab one job. Use a quiet dark background, clear amounts, mint actions and a small amount of color to make categories easy to find.

## Navigation

| Tab | First question | Contents |
| --- | --- | --- |
| Overview | How much can I still spend? | Daily balance chart, income, outflows, recurring status when available, the two latest transactions and remaining to allocate. **See all** opens Activity. |
| Activity | What happened this month? | All transactions in the selected month. Tap a row to review, edit or delete it. |
| Budget | How much still needs a plan? | Remaining to allocate, remaining to spend and six category tiles. Tap a tile for details or switch to List to expand categories in place. Tap a planned subcategory to edit its allocation. |

Zenith requires iOS 26. Use the native `TabView` tab bar with a navigation stack per tab. **+** is a separate round item at the trailing end of the bar ([MonthNavigation](Zenith/DesignSystem/MonthNavigation.swift)): it uses the prominent tab role on iOS 27 and the search position on iOS 26. Leave the circle to the system (plain Liquid Glass on the owner's iPhone); only the glyph is mint at all times, drawn as an original-colour image. Don't draw a custom button over it. Choosing it opens the same editor from every tab and never becomes the selected tab, so dismissing it keeps the current tab. Category detail hides the bar. Tap the month in the header to switch or create a budget; on Overview the year is lighter than the month. Overview's account button (a person symbol) opens a menu headed by the signed-in email with a red **Sign out**, confirmed in a dialog presented from that button.

[Overview](Zenith/DesignSystem/OverviewSummary.swift) shows the recorded running balance, including later entries already in the selected month. Never forecast a transaction or include an unapplied recurring item. Tap a day to inspect its closing balance. **Latest** restores the monthly figure. Income and outflows always describe the full selected month. Include every non-income category in outflows and respect budget exclusions. The recurring row describes pending rules separately.

The system bar handles Liquid Glass, press-and-slide, VoiceOver and text size. Give selection feedback when the tab or entry mode changes and a medium impact on Add. The entry sheet follows the [Transactions study](design/Transactions.png) without glass: a solid `#191C1D` background, the title with a mint **Cancel**, a solid Quick / Manual control, plain rows with hairline separators and one full-width mint action above the keyboard (**Review**, **Save transaction** or **Save changes**), with a coral **Delete transaction** below when editing. The date opens an inline calendar. It opens at 74% of available height and can expand. Quick and Manual share one form: **Review** reads the text, fills Manual and selects it for review; **Quick** returns to the unchanged text. The sheet focuses the Quick text or the Manual amount on open and remembers the last mode chosen on this iPhone. The Manual amount is large with a decimal keypad and no sign control: amounts are entered positive and the category gives the direction. A stored negative amount keeps its sign as text when edited. The date comes from the sheet, never from the parsed text. Activity list search matches notes, categories, dates and amounts within the selected month. Category filters combine with the text query and reset on month changes. Transaction rows show money leaving the budget with a minus and income or refunds without one (display only; stored amounts keep their sign), use one symbol per category, and read "Subcategory · Today" (or the category when there is no note). Activity's List / Calendar switch is the same solid control as Quick / Manual. Calendar filters the selected month by local day; the day heading says "Today" for the current day and shows the net of recorded transactions, and pending recurring items appear under their day as "Due · Review" or "Scheduled". Tapping **+** from Calendar defaults to the selected day. Editing keeps the stored date. Pending rules open recurring review separately from recorded transactions.

## Visual rules

Use [ZenithStyle](Zenith/DesignSystem/ZenithStyle.swift) for shared values. Keep controls and separators native. Leave space around the primary number and use plain rows for repeated information. Reserve raised surfaces for distinct actions such as Recurring.

| Role | Value |
| --- | --- |
| Canvas / raised surface | `#0B0D0E` / `#191C1D` |
| Primary / supporting text | `#F7FAF9` / `#A5ABAE` and native label colors |
| Actions and selection / negative balance | `#75E8BB` / `#FF997F` |
| Income / Expenses / Bills | `#78E0AC` / `#FF997F` / `#FFC66E` |
| Savings / Investments / Debts | `#78D8F4` / `#B7A2FF` / `#F891BC` |
| Spacing and shape | 4 pt inside text groups, 12 pt between items, 16 pt between blocks and 20 pt page margins. Use 18 pt corners for Recurring and 21 pt for Budget tiles. Use a 40 pt circle for transaction symbols. |
| Type | System font with Dynamic Type. Start the main amount at 45 pt medium with quieter cents. Use title 3 semibold for sections, body for rows and subheadline for context. |

- Use [BalanceDisplay, AmountRow and TransactionSummary](Zenith/DesignSystem/MonthRows.swift). Keep both balances explicitly labeled. Format stored amounts as USD with tabular digits. Preserve signs, cents and the existing allocation tolerance. Align row amounts on the right and stack when space runs out.
- Lead with the transaction note when available. Fall back to the subcategory. Keep the category and date visible. Use the same symbol and color in the list and [category summary](Zenith/CategorySummary.swift).
- Label overages in words and show the actual percentage in the list and detail even when the bar is full. Pair color with text or symbols. Aim for at least a 44 pt touch target and test large text.
- Distinguish loading, missing month, empty activity and failure. Offer creation for a missing month, entry for an empty list and retry for failed loads. Keep uncertain writes blocked until recovery. Never fill a failed screen with sample data.

## Extending the app

1. **New screen.** Start inside the tab that owns the task. Activity shares its selected calendar day with Add. Use a navigation link for detail or a sheet for a short edit. Add a case to `MonthTab` and `monthRows` only for a new primary destination.
2. **Shared state.** [BudgetScreen](Zenith/BudgetScreen.swift) owns the selected month, loading, write recovery and editors above the tabs. Pass values and actions into child views. Changing tabs must never fetch data, apply recurring rules or save a transaction. Keep calculations in [ZenithDomain](Domain/Sources/ZenithDomain).
3. **Visual changes.** Change a role in `ZenithStyle` for a global adjustment or a shared row for a repeated layout change. Keep a unique layout in its screen. Update this guide when the direction changes and [check each affected tab](README.md#navegación-y-diseño-en-el-iphone) with long labels, large text, negative balances and empty months.

## Design studies

These studies use fictional data and the early working title Punch. The app remains Zenith. The studies capture ideas beyond the current implementation.

- [Daily use](design/Daily.png) shows the overall hierarchy. The bottom control, Overview chart and Budget tiles are implemented. Activity now offers List and Calendar. Month comparisons remain exploratory.
- [Transaction entry](design/Transactions.png) guides the Quick and Manual selector. Keep the input empty and require review before saving parsed entries.
- [Months](design/Months.png) explores a new month picker and comparisons. The app keeps the existing creation flow and month selection.
