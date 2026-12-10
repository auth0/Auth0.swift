# Testing

- **Framework:** Swift Testing for all new tests. Existing specs use Quick 7.0+ (BDD) + Nimble 13.0+ (assertions).
- **Test Location:** `Auth0Tests/`
- **Coverage Tool:** Slather + Codecov (iOS scheme only in CI)
- **Coverage Threshold:** Tracked via Codecov (`codecov.yml`): project threshold 2%, patch threshold 50%

## Running Tests

```bash
# Run all unit tests via SPM (quickest)
swift test

# Run a specific test spec via xcodebuild
xcodebuild test -project Auth0.xcodeproj \
  -scheme Auth0.iOS \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  -only-testing:Auth0Tests/CredentialsManagerSpec
```

## Swift Testing Conventions (new tests)

New test files use Swift Testing. Don't add new `QuickSpec` files; see `Auth0Tests/MFA/Auth0MFAClientTests.swift` for a reference suite.

- Each file is a `struct` named `<Subject>Tests` in `<Subject>Tests.swift`, with `import Testing`, `import Foundation` and `@testable import Auth0`.
- Each case is an `@Test` function with a descriptive camelCase name, e.g. `decodesEveryField()`. Group related cases in nested `@Suite` structs instead of `describe` / `context`.
- Assert with `#expect(...)`. Unwrap with `try #require(...)`, never a force unwrap. Check thrown errors with `#expect(throws:)`.
- Use `@Test(arguments:)` when the same assertion runs over several inputs.
- Stub the network with a `URLProtocol` mock (e.g. `MockURLProtocol`) on an ephemeral `URLSession`. A mock that holds static state needs `@Suite(.serialized)`, because Swift Testing runs tests in parallel by default.
- Gate platform-specific tests with `#if WEB_AUTH_PLATFORM` / `#if PASSKEYS_PLATFORM`, as in source.
- Add every new file to the matching test targets in `Auth0.xcodeproj` so `xcodebuild` runs it, not only `swift test`.

Run one suite with `-only-testing:Auth0Tests.macOS/<Subject>Tests` (macOS scheme) or `swift test --filter <Subject>Tests`.

## Quick/Nimble Conventions (existing specs)

- Every spec file is a `QuickSpec` subclass named `<Subject>Spec` (e.g., `CredentialsManagerSpec`).
- Behavior is organized with nested `describe` / `context` / `it` blocks.
- `it` descriptions use present tense, declarative style: `"should return credentials when valid"`.
- `beforeEach` / `afterEach` handle setup and teardown.
- `StubURLProtocol` intercepts all network calls — never make real network requests in tests.
- `NetworkStub.clearStubs()` must be called in every `afterEach`.
- Test constants use `UPPER_CAMEL_CASE` names (e.g., `AccessToken`, `ClientId`, `Domain`) declared as file-scope `private let`.
- Combine publishers are tested with Nimble async matchers or `waitUntil`.
- Platform-specific tests are gated with `#if WEB_AUTH_PLATFORM` and `#if PASSKEYS_PLATFORM`.

## Mocking & Test Utilities

- Network: `StubURLProtocol` + `NetworkStub` (register/clear stubs per test)
- Keychain: `SimpleKeychain` is used directly; tests clean up Keychain state in `afterEach`
- Platform guards: tests mirror the same `#if WEB_AUTH_PLATFORM` / `#if PASSKEYS_PLATFORM` flags as source

## Nimble Async Matchers

Use `await expect(value).to(...)` — not `expect(value).toEventually(...)` with a synchronous expectation, which produces flaky tests under Swift concurrency.
