# <img src="assets/plusvpn-logo.svg" alt="PlusVPN logo" width="120" />

# PlusVpn — Privacy-focused, cross-platform VPN (in development)

## فارسی | معرفی پروژه

**PlusVpn یک پروژه مستقل VPN در حال توسعه است که هدف آن فراهم‌کردن اتصال امن و ساده به VPN در Android، iOS و Windows از طریق یک حساب کاربری، مدیریت دستگاه‌ها و Backend مستقل از ارائه‌دهندگان VPN خارجی است.** پروژه در مرحله طراحی و پیاده‌سازی اولیه قرار دارد و هنوز سرویس VPN آماده استفاده در محیط عملیاتی نیست.

### چشم‌انداز و قابلیت‌های کلیدی

- **یک حساب PlusVpn:** یک حساب برای مدیریت دستگاه‌ها و تنظیمات اتصال؛ برای استفاده از سرویس اصلی PlusVpn نیازی به حساب ارائه‌دهنده VPN ثالث نیست.
- **طراحی چندسکویی:** برنامه‌های Android، iOS و Windows با معماری سرویس مشترک در برنامه توسعه قرار دارند.
- **طراحی تونل مبتنی بر WireGuard:** استفاده از پروتکل مدرن و بررسی‌شده به‌جای طراحی رمزنگاری اختصاصی.
- **مدیریت چند دستگاه:** ثبت، مشاهده، نام‌گذاری و لغو دسترسی دستگاه‌ها؛ هر دستگاه کلید WireGuard مستقل خواهد داشت.
- **انتخاب سرور یا موقعیت:** انتخاب در نظر گرفته‌شده از میان Gatewayهای واجد شرایط PlusVpn، به‌صورت دستی یا خودکار بر اساس دسترس‌پذیری و سیاست‌های سرویس.
- **معماری مستقل از ارائه‌دهنده:** سرورها و حساب‌های PlusVpn از اتصال‌های اختیاری به سرویس‌های VPN خارجی جدا هستند.
- **امنیت از ابتدا در طراحی:** کلید خصوصی کلاینت روی دستگاه باقی می‌ماند؛ کنترل مالکیت در سمت سرور انجام می‌شود و اطلاعات محرمانه نباید در مخزن کد ذخیره شوند.
- **قابلیت توسعه آینده:** طراحی اتصال اختیاری به ارائه‌دهندگان خارجی و جابه‌جایی خودکار مبتنی بر سهمیه، مشروط به API رسمی، شرایط سرویس و داده سهمیه معتبر.

### تفاوت‌ها و مزیت‌های هدف‌گذاری‌شده

- **تجربه یکپارچه حساب و دستگاه** در برنامه‌های موبایل و دسکتاپ آینده، بدون الزام به حساب جداگانه سرویس‌دهنده خارجی برای استفاده اصلی PlusVpn.
- **معماری ماژولار و شفاف:** کلاینت، Backend مدیریتی و Gateway VPN از هم جدا هستند و می‌توانند مستقل توسعه یا اداره شوند.
- **کنترل کاربر بر دستگاه‌ها:** مسیر روشن برای مدیریت چند دستگاه و لغو دسترسی، بدون تغییر پروتکل VPN.
- **پایه امنیت‌محور:** عدم استفاده از رمزنگاری سفارشی، عدم ارسال کلید خصوصی دستگاه به سرور و توجه مشخص به کنترل دسترسی، مدیریت اسرار و آزمون نشت ترافیک.
- **شفافیت در وضعیت پروژه:** قابلیت‌های برنامه‌ریزی‌شده از موارد پیاده‌سازی‌شده و آزموده‌شده در محیط عملیاتی تفکیک می‌شوند.

> این موارد اهداف پروژه و تفاوت‌های معماری آن هستند، نه ادعای اثبات‌شده درباره سرعت، برتری حریم خصوصی، پایداری یا هم‌سطح بودن امکانات با VPNهای تجاری شناخته‌شده. تاکنون آزمون مقایسه‌ای انجام نشده است.

### وضعیت قابلیت‌ها و پیاده‌سازی

| بخش | وضعیت |
|---|---|
| اسکلت Backend مبتنی بر FastAPI و مسیرهای سلامت، احراز هویت و دستگاه | کد اولیه موجود؛ هنوز آماده محیط عملیاتی نیست |
| ثبت‌نام و ورود کاربر و احراز هویت JWT | پیاده‌سازی اولیه؛ بررسی امنیتی و تست لازم است |
| ثبت دستگاه و مدیریت مبتنی بر مالکیت کاربر | پیاده‌سازی اولیه؛ چرخه Gateway باید اعتبارسنجی شود |
| آداپتور Gateway مبتنی بر WireGuard | اتصال اولیه؛ روی Gateway عملیاتی آزمایش نشده |
| کلاینت Android | برنامه‌ریزی‌شده |
| کلاینت iOS | برنامه‌ریزی‌شده؛ نیازمند قابلیت‌های Apple Network Extension و رعایت الزامات پلتفرم |
| کلاینت Windows | برنامه‌ریزی‌شده |
| انتخاب سرور و تحویل امن تنظیمات تونل | پیش‌نویس طراحی/API؛ هنوز به‌صورت انتها‌به‌انتها پیاده‌سازی نشده |
| جابه‌جایی خودکار میان حساب‌های ارائه‌دهندگان خارجی | فقط سند طراحی؛ وابسته به APIهای مجاز ارائه‌دهنده |
| استقرار عملیاتی، Routing/NAT/DNS، محافظت در برابر نشت و پایش | تکمیل نشده |

### مستندات پروژه

- [معماری](docs/architecture.md)
- [برنامه چندسکویی](docs/cross-platform-plan.md)
- [معماری WireGuard](docs/wireguard-architecture.md)
- [پیش‌نویس API](docs/api-draft.md)
- [مدیریت حساب، دستگاه و سرور](docs/account-device-server-management.md)
- [طراحی چندحسابی و جابه‌جایی خودکار](docs/multi-account-auto-switch.md)
- [راهنمای Backend](backend/README.md)
- [راهنمای Client](client/README.md)
- [راهنمای استقرار](deploy/README.md)
- [برنامه تست و اعتبارسنجی](tests/README.md)

### ساختار مخزن

- `backend/` — API و سرویس مدیریتی
- `client/` — برنامه‌های کلاینت و منطق مشترک در نظر گرفته‌شده
- `config/` — نمونه تنظیمات امن و Schemaها
- `deploy/` — قالب‌ها و راهنمای استقرار و عملیات
- `docs/` — معماری، مستندات پلتفرم و امنیت
- `tests/` — برنامه تست واحد، یکپارچه و پلتفرمی

### نقشه راه توسعه

1. تقویت امنیت و تست APIهای حساب، نشست و دستگاه.
2. پیاده‌سازی فهرست سرورها، بررسی صلاحیت و تحویل امن تنظیمات اتصال.
3. استقرار و اعتبارسنجی Gateway WireGuard شامل Routing، NAT، DNS، IPv4/IPv6 و جلوگیری از نشت.
4. ساخت و اعتبارسنجی کلاینت Android و چرخه اتصال تونل.
5. ساخت کلاینت iOS با قابلیت‌های لازم و رعایت الزامات پلتفرم.
6. ساخت کلاینت Windows و مدیریت شبکه متناسب با پلتفرم.
7. افزودن بررسی امنیتی، تست‌های خودکار یکپارچه، پایش، مستندات و فرایند انتشار.

### امنیت

رمز عبور، Token، کلید خصوصی یا تنظیمات واقعی کاربران را در مخزن ذخیره نکنید. در نمونه‌ها از مقادیر جایگزین و در سرویس مستقر از مدیریت امن اسرار استفاده شود. پیش از انتشار عملیاتی، HTTPS/TLS، چرخه امن Token، محدودسازی درخواست، مهاجرت دیتابیس، ثبت رویدادهای قابل ممیزی، سخت‌سازی Gateway و تست دسترسی غیرمجاز، نشت DNS/IPv4/IPv6، اتصال مجدد و بازیابی خطا ضروری است.

### وضعیت فعلی

**توسعه اولیه؛ آماده استفاده عملیاتی نیست.** بخشی از اسکلت Backend و مستندات طراحی وجود دارد، اما کلاینت‌های چندسکویی، اتصال کامل VPN، زیرساخت عملیاتی، آزمون‌های عملکردی مقایسه‌ای و ممیزی مستقل امنیت هنوز فراهم نشده‌اند.

مشارکت، بازخورد و گزارش Issue پذیرفته می‌شود. پیش از اتکا به PlusVpn برای ترافیک حساس، وضعیت پروژه و مستندات را بررسی کنید.

---

## English | Project Overview

**PlusVpn is an independent VPN project in development, aiming to provide secure and simple VPN access on Android, iOS, and Windows through one user account, device management, and a backend independent of external VPN providers.** The project is in early design and implementation and is not yet a production-ready VPN service.

### Vision and key capabilities

- **One PlusVpn account:** one account to manage devices and connection preferences; no third-party VPN-provider account is required for the core PlusVpn service.
- **Cross-platform direction:** Android, iOS, and Windows apps are planned around a shared service architecture.
- **WireGuard-based tunnel design:** use a modern, reviewed protocol rather than inventing custom cryptography.
- **Multi-device management:** enroll, view, name, and revoke devices; each device will have its own WireGuard key pair.
- **Server or location selection:** planned selection among eligible PlusVpn gateways, manually or automatically according to availability and service policy.
- **Provider-independent architecture:** PlusVpn servers and accounts remain separate from optional integrations with external VPN services.
- **Security by design:** client private keys stay on the device; ownership checks are performed server-side; secrets must not be stored in the source repository.
- **Room to grow:** optional external-provider integrations and quota-based automatic switching are documented as future directions, subject to official APIs, service terms, and reliable quota data.

### Target differentiators and advantages

- **A unified account and device experience** across future mobile and desktop apps, without requiring a separate external-provider account for core PlusVpn access.
- **Transparent, modular architecture:** the client, backend control plane, and VPN gateway are separate and can evolve or operate independently.
- **User control over devices:** a clear path to managing multiple devices and revoking access without changing the VPN protocol.
- **Security-conscious foundations:** no custom cryptography, no uploading device private keys to the server, and explicit attention to access control, secret handling, and traffic-leak testing.
- **Honest project status:** planned features are distinguished from implemented and production-tested functionality.

> These are project goals and architectural differentiators, not proven claims about speed, privacy superiority, uptime, or feature parity with established commercial VPNs. No comparative benchmarks have been run.

### Feature and implementation status

| Component | Status |
|---|---|
| FastAPI backend scaffold, health/auth/device routes | Initial code present; not production-ready |
| User registration and login, JWT authentication | Initial implementation; security review and tests required |
| Device enrollment and owner-scoped management | Initial implementation; gateway lifecycle needs validation |
| WireGuard gateway adapter | Starter integration; not tested on a live gateway |
| Android client | Planned |
| iOS client | Planned; Apple Network Extension capability and platform requirements apply |
| Windows client | Planned |
| Server selection and secure tunnel-config delivery | Design/API draft; not yet implemented end-to-end |
| Automatic switching between external provider accounts | Design document only; depends on supported provider APIs |
| Production deployment, routing/NAT/DNS, leak protection, monitoring | Not complete |

### Project documentation

- [Architecture](docs/architecture.md)
- [Cross-platform plan](docs/cross-platform-plan.md)
- [WireGuard architecture](docs/wireguard-architecture.md)
- [API draft](docs/api-draft.md)
- [Account, device, and server management](docs/account-device-server-management.md)
- [Multi-account and auto-switch design](docs/multi-account-auto-switch.md)
- [Backend guide](backend/README.md)
- [Client guide](client/README.md)
- [Deployment guide](deploy/README.md)
- [Tests and validation plan](tests/README.md)

### Repository layout

- `backend/` — control-plane API and service
- `client/` — planned client apps and shared client logic
- `config/` — safe example configuration and schemas
- `deploy/` — deployment templates and operational guides
- `docs/` — architecture, platform notes, and security
- `tests/` — unit, integration, and platform test plans

### Development roadmap

1. Harden and test account, session, and device APIs.
2. Implement server inventory, eligibility checks, and secure connection-configuration delivery.
3. Deploy and validate a WireGuard gateway, including routing, NAT, DNS, IPv4/IPv6, and leak protection.
4. Build and validate the Android client and tunnel lifecycle.
5. Build the iOS client with required capabilities and platform compliance.
6. Build the Windows client and platform-specific networking behavior.
7. Add security review, automated integration tests, monitoring, documentation, and release processes.

### Security

Never commit passwords, tokens, private keys, or real user configuration. Use placeholders in examples and managed secrets in deployed services. Before production, require HTTPS/TLS, secure token lifecycle, rate limiting, database migrations, auditability, gateway hardening, and tests for unauthorized access, DNS/IPv4/IPv6 leaks, reconnects, and failure recovery.

### Current status

**Early development / not production-ready.** Some backend scaffolding and design documentation exist, but cross-platform clients, end-to-end VPN connectivity, production infrastructure, comparative performance benchmarks, and independent security audits are not yet available.

Contributions, feedback, and issue reports are welcome. Please review the project status and documentation before relying on PlusVpn for sensitive traffic.