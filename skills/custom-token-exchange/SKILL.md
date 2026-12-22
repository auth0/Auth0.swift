---
name: custom-token-exchange
description: Use when adding Custom Token Exchange (exchanging an external or legacy token for Auth0 tokens) to an iOS or macOS app built with Auth0.swift — exchanging a partner token and storing the resulting credentials.
metadata:
  library_version: 3.3.1
---

# Auth0.swift — Custom Token Exchange

**Minimum version:** 2.14.0 (`organization:` from 2.16.0). The snippet is for 3.x.

```swift
import Auth0

func exchange(partnerToken: String) async throws {
    let credentialsManager = CredentialsManager(authentication: Auth0.authentication())

    let credentials = try await Auth0
        .authentication()
        .customTokenExchange(subjectToken: partnerToken,
                             subjectTokenType: "urn:acme:legacy-token",
                             audience: "https://api.example.com",
                             scope: "openid profile email offline_access")
        .validateClaims()   // 3.0.0+: validate the returned ID token (opt-in)
        .start()
    try credentialsManager.store(credentials: credentials)
}
```

## Gotchas

- In 3.x `store(credentials:)` throws and returns nothing: write `try credentialsManager.store(credentials:)`. `_ = credentialsManager.store(...)` is 2.x code and doesn't compile on 3.x.
- Don't copy the SDK's own DocC or example `subjectTokenType: "urn:ietf:params:oauth:token-type:jwt"`; `urn:ietf` is reserved.
- Keep `offline_access` in `scope` (the 3.x default has it): without it no refresh token is returned and `credentials()` fails with `.noRefreshToken` once the access token expires.
- Delegation/impersonation: pass `actorToken: ActorToken(token:tokenType:)` (2.22.0+). With an actor Auth0 issues no refresh token, so don't rely on `CredentialsManager` renewal.

Tenant setup (client enablement, the Custom Token Exchange Action and profile), `subject_token_type` rules, and CTE error codes are SDK-independent and not covered here.
