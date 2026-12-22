# Docs Update Rules

## Tracked Docs

| File | Covers | Exists |
|------|--------|--------|
| `README.md` | Installation (SPM/Carthage), quick-start, configuration (`Auth0.plist`), callback URL setup, Web Auth setup | ✅ present |
| `EXAMPLES.md` + `examples/` | `EXAMPLES.md` is an index; `examples/` holds runnable code samples split per feature — Web Auth, Credentials Manager, Authentication API, MFA, My Account API, Logging, Advanced Features | ✅ present |
| `skills/<feature>/SKILL.md` | Agent guidance per feature (`mfa`, `organizations`, `passkeys`, `custom-token-exchange`): minimum version, the working call sequence, gotchas | ✅ present |

## When You Change Code, Update These Docs

| When this changes | Update |
|-------------------|--------|
| Public API added to `Authentication`, `WebAuth`, `CredentialsManager`, `MFAClient`, or `MyAccount` protocols | `examples/` — add a usage sample to the relevant file |
| Public API removed or renamed in any protocol | `README.md` + `examples/` — remove or update every reference to the old symbol |
| Installation requirements change (new platform minimum, new Xcode requirement, new package version) | `README.md` — Requirements and Installation sections; also update the version pin in the Carthage snippet |
| `Auth0.plist` keys or SDK initialisation options change | `README.md` — Configure the SDK section |
| Callback / logout URL setup changes | `README.md` — Configure Web Auth section |
| New integration pattern supported (e.g., new grant type, new provider, new EA feature) | `examples/` — add a new file with a runnable example and link it from `EXAMPLES.md` |
| DPoP behaviour changes (key generation, nonce handling, logout) | `examples/web-auth.md` (DPoP) and `examples/authentication-api/dpop.md` |
| My Account API methods added, removed, or promoted from EA to GA | `examples/my-account-api.md` |
| Biometric auth options or `CredentialsManager` init signature changes | `examples/credentials-manager.md` (Biometric authentication) |
| Behaviour, API, option, default, or error of a feature that has a skill | `skills/<feature>/SKILL.md` — code sample, Gotchas, and the **Minimum version** line (the release the change ships in) |
| API of a feature that has a skill removed, renamed, or deprecated | `skills/<feature>/SKILL.md` — remove or replace every mention; a skill must never describe an API that no longer exists |

Skills: edit only the affected `skills/<feature>/SKILL.md`. Skip it when the change doesn't alter how the feature is used (refactors, internal fixes, tests). Don't edit `metadata.library_version` by hand; the release sets it through `.shiprc`. A new skill must be listed in `.shiprc` `files` with the `library_version: {MAJOR}.{MINOR}.{PATCH}` pattern, or the release won't bump it; `Auth0Tests/SkillsTests.swift` fails when it is missing.

> When you touch code that maps to a doc above, update that doc **in the same PR** — do not defer.
