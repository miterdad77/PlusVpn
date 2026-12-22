# Multi-Account VPN Management and Automatic Switching

## Goal

Plan a PlusVpn client feature that can manage multiple VPN provider accounts and optionally switch between eligible accounts when the current account approaches a user-defined usage/remaining-quota threshold.

This is a provider-integration feature, not a way to bypass provider subscription limits or account-sharing rules. Each provider adapter must use documented, authorized APIs and respect the provider's terms.

## Client experience

- Accounts screen lists configured provider accounts, connection/availability state, and quota/expiry data only when the provider supplies it reliably.
- User can add, edit, re-authenticate, set preferred order, or remove an account.
- Automatic account switching has an explicit enable/disable toggle and is OFF by default.
- Threshold is configurable from 1% to 99%; default suggestion is 90%. Clarify in UI whether threshold means usage consumed or quota remaining. Recommended semantics: switch when 90% of the current account's supported quota has been consumed (10% remains).
- Manual switch and reconnect controls remain available.
- Show a clear notification/log entry when switching succeeds or fails.

## Switching policy

1. Confirm the current account is connected and its provider adapter reports quota/usage with a known timestamp and reliable semantics.
2. Compare reported usage against the configured threshold.
3. Select the next account in user-defined priority order that is authenticated, eligible, and has enough available quota according to provider data.
4. Establish the replacement tunnel and verify it is healthy before switching routes where the platform supports safe handover.
5. If make-before-break is unavailable, warn that a brief interruption may occur and use a controlled disconnect/reconnect sequence.
6. If the next account fails, retain or restore the current connection when possible; never loop rapidly between accounts.
7. Apply cooldown, retry limits, and event logging. Never switch based on stale or unknown quota data.

## Provider integration requirements

- Define a provider adapter interface for account authentication, status, quota/usage, eligibility, and connection profile acquisition.
- Implement an adapter only after confirming the provider has an authorized integration path.
- Do not scrape private web pages, automate CAPTCHA, bypass MFA, or store provider passwords in plaintext.
- Prefer OAuth/device authorization or provider-approved token storage. Keep credentials/tokens in OS secure storage (Android Keystore, iOS Keychain, Windows Credential Manager).
- Do not assume Mozilla VPN / Firefox-branded VPN products expose a multi-account API or quota endpoint. Validate availability, terms, and account-sharing restrictions before implementation.
- WireGuard itself does not define provider-account quota or billing data; quota support is provider-specific.

## Suggested data model

- ProviderAccount: local ID, provider key, display label, auth reference/token handle, status, priority, created/updated timestamps.
- QuotaSnapshot: account ID, quota type/unit, total, used or remaining, observation timestamp, source/reliability marker.
- AutoSwitchSettings: enabled, threshold percent, threshold meaning, account order, cooldown, minimum available quota, notification preference.
- SwitchEvent: timestamp, source account, target account, trigger, result, failure category.

Do not store raw passwords, private WireGuard keys, or sensitive provider secrets in the repository or ordinary application preferences.

## MVP phases

1. Build provider-neutral account management UI/data model and manual account selection.
2. Add one provider adapter only if documented authorization and quota/status support are verified.
3. Add opt-in threshold-based auto-switching, stale-data checks, cooldown, rollback, and notifications.
4. Add integration tests for threshold boundaries, unavailable accounts, failed handover, stale quota, and repeated switching.
5. Verify provider terms, privacy policy, and platform-specific VPN permission flows before release.

## Open product decisions

- Threshold represents quota consumed (recommended) or quota remaining?
- Switch at threshold, or only when the account is near exhaustion?
- Should accounts be grouped by provider, subscription, or profile?
- Is a brief connection interruption acceptable on platforms where seamless tunnel handover is unavailable?
