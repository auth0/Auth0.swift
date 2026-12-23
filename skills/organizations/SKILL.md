---
name: organizations
description: Use when adding Auth0 Organizations to an iOS/macOS app built with Auth0.swift — org login, accepting invitation links, and reading org_id.
metadata:
  library_version: 3.3.1
---

# Auth0.swift — Organizations

**Minimum version:** 1.34.0 (`.organization` and `.invitationURL` are in 1.32.0, `credentialsManager.user` in 1.34.0). The snippet uses the 3.x `.useCredentialsManager(_:)` (3.0.0+: it stores the credentials before the callback, and a store failure is `WebAuthError.credentialsManagerError`) and `credentialsManager.userProfile()`. On 1.34-2.x drop `.useCredentialsManager`, call `credentialsManager.store(credentials:)` in the callback (it returns Bool there), and read the `credentialsManager.user` property instead.

```swift
Auth0.webAuth()
    .useCredentialsManager(credentialsManager)
    .organization("org_abc123")
    .start { result in
        guard case .success = result else { return }
        // read the profile only here, after the store: start() returns before this callback runs
        let profile = try? credentialsManager.userProfile()
        let orgId = profile?.customClaims?["org_id"] as? String
    }

// or, to accept an invitation (the https Universal Link that opened the app); only one login is active at a time
Auth0.webAuth()
    .useCredentialsManager(credentialsManager)
    .invitationURL(url)
    .start { result in /* same handling as above */ }
```

## Gotchas

- Use `.organization(_:)` and `.invitationURL(_:)`, never `.parameters(["organization": …, "invitation": …])`.
- For an invite, use `.invitationURL(url)` alone. Chaining your default `.organization(...)` with it makes ID-token validation expect the default while the request carries the link's org, so invites to other orgs fail.
- Pass the org ID (`org_…`). Any other value is validated against `org_name`, which tokens carry only if the tenant allows organization names in the Authentication API; otherwise login fails (`.idTokenValidationFailed`).
- Read `org_id` via `credentialsManager.userProfile()` (3.x), not by Base64-decoding the ID token.
- Invitation links are https only. The app needs a Universal Link for the Application Login URI host.

Tenant setup (application organization settings, connections, invitation prerequisites), the invitation link format, and `org_id`/`org_name` token semantics are SDK-independent and not covered here.
