# Zenith Budget: iOS-first agent notes

This supplements the root `AGENTS.md` for work under `ios/`. That file's rules on communication,
approval prompts, data correctness, security, and UI still apply. Read it too.

Zenith is a personal budgeting app with one user. It began as a website and is
being migrated to the SwiftUI iPhone app in `ios/`, so iOS is where the work goes.

## iOS layout

```text
ios/Zenith.xcodeproj          Xcode project; one app target "Zenith", shared scheme "Zenith"
ios/Zenith/                   SwiftUI app: screens, session, Supabase access, quick-entry parser
  ZenithApp.swift             @main entry, sign-in gate
  BudgetScreen.swift          month view
  TransactionEditor.swift     add/edit transactions
  AllocationEditor.swift      edit allocations
  SessionModel.swift          auth session (@MainActor @Observable), Supabase client setup
  SupabaseBudgetRepository.swift  Supabase reads/writes behind the BudgetRepository protocol
  TransactionParser.swift     calls the web /api/parse-transaction endpoint
ios/Domain/                   local Swift package "ZenithDomain" (no dependencies; runs on macOS too)
  Sources/ZenithDomain/       pure rules: Budget, MonthMath, PhaseZeroRules, ActivityWriteGate
  Tests/ZenithDomainTests/    Swift Testing tests + zenith-fase0-fixtures.json
ios/README.md                 device setup and manual checks on a phone
```

The app target links the local `Domain` package and `supabase-swift` 2.55.8.
`ios/Zenith/` is a file-system-synchronized group, so new files there are picked up automatically.

## iOS build and test (macOS with Xcode 16+)

From the repo root:

```sh
# Domain tests (fast, no simulator needed)
swift test --package-path ios/Domain

# Build the app for the simulator (same command as ios/README.md)
xcodebuild -project ios/Zenith.xcodeproj -scheme Zenith -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build
```

The `Zenith` scheme has no test targets, so there is no `xcodebuild test` command yet.
Automated tests live in the `ZenithDomain` package. Put new logic there when it does not need SwiftUI or Supabase.

## Swift conventions seen in the code

- Swift 6 language mode, iOS 26 minimum for the app (the `ZenithDomain` package still declares iOS 17).
- Domain code is pure Foundation logic in caseless enums used as namespaces (`MonthMath`, `BudgetCalculator`, `TransactionValidation`). Types shared with the app are `public`; internal ones are tested with `@testable import ZenithDomain`.
- Domain models are value types (`struct`/`enum`) marked `Sendable`, often `Codable` and `Equatable`.
- Money is `Decimal`, not `Double`. Dates and months are strings (`"YYYY-MM-DD"`, `"YYYY-MM"`) handled by `MonthMath` in the phone's local time zone.
- Tests use Swift Testing: `@Test func ...`, `#expect`, `try #require`, and `@Test(arguments:)` for tables of cases. `PhaseZeroTests` reads cases from the JSON fixture file.
- Comments often note where behavior must match the web. Keep iOS and web calculations in agreement unless a change says otherwise.
- Writes that fail or have an unknown outcome are reported, not shown as success (`WriteDisposition`, `ActivityWriteGate`).

## Legacy web (short)

The website is the older version. Only touch it when asked.

```sh
npm ci                               # install
npm run build                        # Vite build
./node_modules/.bin/tsc --noEmit     # typecheck (see note)
```

Note: `@types/react` is not installed, so this typecheck currently misses a real error.
It becomes accurate once `@types/react` is added and one small type fix is made in `hooks/useRecurring.ts`.

## Definition of done

1. For behavior that can be tested in `ios/Domain`, add or update a Swift test in `ios/Domain/Tests/ZenithDomainTests/` that fails before the change and passes after it, following "What makes a good test here" below. For app-only behavior that cannot be tested in `ios/Domain`, until the `Zenith` scheme has a test target, verify it manually on a device and report in the PR why a Domain test does not apply, the device and OS version, the steps, expected and actual results, and anything left unverified.
2. `swift test --package-path ios/Domain` passes, and the app builds with the `xcodebuild ... build` command above (on a Mac).
3. Paste the commands you ran and their output into the PR description, and say what is still unverified (for example, behavior checked only on a phone).
4. Do not weaken tests: do not delete, skip, or loosen assertions, and do not edit fixtures to make a failing test pass.

## What makes a good test here

Fewer, meaningful tests beat many shallow ones. Extra tests are not extra credit.

- One test per behavior you changed. For a bug fix, the test reproduces the bug. Add more only when asked.
- Every new test must catch a realistic mistake. In the PR, list each new test with one line naming the bug it would catch. If you can't name one, don't add the test.
- Test behavior, not internals: budget totals, month rollovers, recurring rules, validation results. Not which helper was called.
- Prefer adding a row to an existing `@Test(arguments:)` table or the JSON fixtures over writing a new test function.
- Don't test: trivial getters or initializers, `Codable` round-trips of plain structs, SwiftUI layout, things the compiler already guarantees, or Supabase and Foundation themselves.
