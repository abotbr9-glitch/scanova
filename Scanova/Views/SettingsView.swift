import SwiftUI
import StoreKit

struct SettingsView: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var security: SecurityService
    @EnvironmentObject var subscriptions: SubscriptionService
    @AppStorage("scanova.language") private var language = "ar"
    @AppStorage("scanova.appearance") private var appearance = "system"
    @State private var showPaywall = false
    @State private var passcode = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(l.s("حماية ملفاتك من الحذف", "Protect your files from deletion")) {
                    ICloudBackupCard(l: l)
                }
                Section {
                    Button { showPaywall = true } label: {
                        HStack {
                            Image(systemName: "crown.fill").foregroundStyle(Theme.warning)
                            VStack(alignment: .leading) {
                                Text(planName).bold().foregroundStyle(.primary)
                                Text(l.s("إدارة الاشتراك والمزايا", "Manage subscription & benefits"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                        }
                    }
                }
                Section(l.s("اللغة والمظهر", "Language & Appearance")) {
                    Picker(l.s("اللغة", "Language"), selection: $language) {
                        Text("العربية").tag("ar"); Text("English").tag("en")
                    }
                    Picker(l.s("المظهر", "Appearance"), selection: $appearance) {
                        Text(l.s("حسب النظام", "System")).tag("system")
                        Text(l.s("فاتح", "Light")).tag("light")
                        Text(l.s("داكن", "Dark")).tag("dark")
                    }
                }
                Section(l.s("الأمان", "Security")) {
                    Toggle(l.s("قفل التطبيق ببصمة الوجه", "Lock app with Face ID"),
                           isOn: Binding(get: { security.lockEnabled },
                                         set: { security.setLockEnabled($0) }))
                    HStack {
                        SecureField(l.s("رمز دخول بديل", "Backup passcode"), text: $passcode)
                            .keyboardType(.numberPad)
                        Button(l.s("تعيين", "Set")) {
                            if passcode.count >= 4 {
                                security.setPasscode(passcode); passcode = ""
                                message = l.s("تم تعيين رمز الدخول.", "Passcode set.")
                            } else {
                                message = l.s("الرمز 4 أرقام على الأقل.", "Passcode needs at least 4 digits.")
                            }
                        }
                    }
                    Text(l.s("عند تفعيل القفل تُخفى محتويات التطبيق في شاشة التطبيقات الأخيرة ويُطلب الفتح عند العودة.",
                             "With lock on, app content is hidden in the app switcher and unlock is required on return."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(l.s("التخزين", "Storage")) {
                    HStack { Text(l.s("حجم المستندات", "Documents size")); Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: store.storageBytes, countStyle: .file))
                            .foregroundStyle(.secondary) }
                    HStack { Text(l.s("عدد المستندات", "Documents")); Spacer()
                        Text("\(store.active.count)").foregroundStyle(.secondary) }
                    Text(store.icloudEnabled
                         ? l.s("النسخ الاحتياطي مفعّل: نسخة في iCloud الخاص بك، ولا خادم منّا.",
                               "Backup is on: a copy lives in your own iCloud, with no server of ours.")
                         : l.s("النسخ الاحتياطي غير مفعّل: الملفات داخل التطبيق فقط، وحذف التطبيق يحذفها نهائياً.",
                               "Backup is off: files live only inside the app, and deleting the app deletes them permanently."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section(l.s("حول", "About")) {
                    NavigationLink(l.s("سياسة الخصوصية", "Privacy Policy")) { LegalView(l: l, privacy: true) }
                    NavigationLink(l.s("شروط الاستخدام", "Terms of Use")) { LegalView(l: l, privacy: false) }
                    NavigationLink(l.s("المساعدة والدعم", "Help & Support")) { HelpView(l: l) }
                    HStack { Text(l.s("الإصدار", "Version")); Spacer()
                        Text("1.0").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle(l.s("الإعدادات", "Settings"))
            .sheet(isPresented: $showPaywall) { PaywallView(l: l) }
            .alert(message ?? "", isPresented: Binding(get: { message != nil },
                   set: { if !$0 { message = nil } })) { Button(l.s("حسناً", "OK")) { message = nil } }
        }
    }
    private var planName: String {
        switch subscriptions.tier {
        case .free: return l.s("الخطة المجانية", "Free Plan")
        case .plus: return "PAXDOC Plus"
        case .pro: return "PAXDOC Pro"
        }
    }
}


/// Prominent iCloud backup card: the ON/OFF consequence is spelled out
/// in plain words so nobody is surprised after deleting the app.
struct ICloudBackupCard: View {
    let l: L
    @EnvironmentObject var store: DocumentStore
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "icloud.fill")
                    .font(.system(size: 34)).foregroundStyle(Theme.navy)
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.s("النسخ الاحتياطي في iCloud الخاص بك",
                             "Backup to your own iCloud"))
                        .font(.headline)
                    Text(l.s("يعمل تلقائياً — بدون خادم منّا، النسخة في حسابك أنت، وأطفئه هنا إن أردت",
                             "Automatic — no server of ours; the copy is in your account. Turn it off here if you wish"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { store.icloudEnabled },
                                         set: { store.setICloudEnabled($0) }))
                    .labelsHidden()
            }
            if store.icloudEnabled {
                Label(l.s("مفعّل: مستنداتك وفواتيرك المحفوظة تُنسخ إلى iCloud الخاص بك، وإذا حذفت التطبيق وأعدت تثبيته ترجع ملفاتك.",
                          "On: your documents and saved invoices are copied to your own iCloud, and if you delete and reinstall the app your files come back."),
                      systemImage: "checkmark.shield.fill")
                    .font(.subheadline).foregroundStyle(.green)
            } else {
                Label(l.s("غير مفعّل: ملفاتك داخل التطبيق فقط، وإذا حذفت التطبيق تُحذف ملفاتك نهائياً ولا ترجع.",
                          "Off: your files live only inside the app, and if you delete the app your files are deleted permanently and do not come back."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(Theme.danger)
            }
            statusLine
            if store.hasCloudBackup && !store.icloudEnabled {
                PrimaryButton(title: l.s("استرجاع ملفاتي من iCloud",
                                         "Restore my files from iCloud"),
                              icon: "icloud.and.arrow.down.fill") {
                    store.restoreFromICloud()
                }
                .buttonStyle(.borderless)
            }
            if store.icloudEnabled {
                // Always visible: tapping gives immediate feedback
                // (spinner + "Backing up…" + disabled) instead of the
                // button vanishing/flashing and looking dead.
                Button {
                    store.syncICloudNow(manual: true)
                } label: {
                    HStack(spacing: 8) {
                        if store.icloudStatus == .syncing {
                            ProgressView()
                            Text(l.s("جارٍ النسخ إلى iCloud…",
                                     "Backing up to iCloud…"))
                        } else {
                            Image(systemName: "icloud.and.arrow.up.fill")
                            Text(l.s("انسخ الآن وتحقق من الاكتمال",
                                     "Back up now and verify completion"))
                        }
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(store.icloudStatus == .syncing)
            }
            if store.hasCloudBackup {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(l.s("حذف نسخة iCloud", "Delete the iCloud copy"),
                          systemImage: "trash")
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .confirmationDialog(
                    l.s("حذف نسخة iCloud؟ ملفاتك على الجهاز تبقى كما هي.",
                        "Delete the iCloud copy? Files on this device stay untouched."),
                    isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button(l.s("احذف نسخة iCloud", "Delete iCloud copy"),
                           role: .destructive) { store.deleteICloudBackup() }
                    Button(l.s("إلغاء", "Cancel"), role: .cancel) {}
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// Plain words only: how many files remain and why. No file names.
    private func pendingText(_ detail: String) -> String {
        let parts = detail.split(separator: "|")
        let count = parts.first.map(String.init) ?? ""
        switch parts.last.map(String.init) ?? "" {
        case "uploading":
            return l.s("باقي \(count) ملف يُرفع الآن إلى iCloud. انتظر واتصل بـ Wi-Fi، وإذا كانت مساحة iCloud شبه ممتلئة فقد يتوقف الرفع حتى تحرّر مساحة.",
                       "\(count) files are still uploading to iCloud. Wait on Wi-Fi; if your iCloud storage is nearly full the upload can stall until you free space.")
        case "error":
            return l.s("تعذّر رفع \(count) ملف — غالباً مساحة iCloud ممتلئة أو الاتصال ضعيف. حرّر مساحة أو اتصل بـ Wi-Fi ثم اضغط «انسخ الآن».",
                       "\(count) files could not upload — usually full iCloud storage or a weak connection. Free space or join Wi-Fi, then tap Back up now.")
        case "missing":
            return l.s("لم تبدأ النسخة بعد. اتصل بالإنترنت واضغط «انسخ الآن».",
                       "The backup has not started yet. Connect to the internet and tap Back up now.")
        default:
            return l.s("باقي \(count) ملف لم يكتمل رفعه، وستتم إعادة المحاولة تلقائياً. لا تحذف التطبيق الآن.",
                       "\(count) files have not finished uploading; retrying automatically. Do not delete the app now.")
        }
    }

    @ViewBuilder private var statusLine: some View {
        switch store.icloudStatus {
        case .off:
            EmptyView()
        case .syncing:
            HStack(spacing: 8) {
                ProgressView()
                Text(l.s("جارٍ النسخ إلى iCloud… لا تحذف التطبيق حتى يظهر «اكتمل النسخ».",
                         "Backing up to iCloud… do not delete the app until it says the backup is complete."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .pendingUpload(let detail):
            Label(l.s("الرفع إلى iCloud لم يكتمل بعد — لا تحذف التطبيق الآن. اتصل بالإنترنت وانتظر حتى يظهر «اكتمل النسخ».",
                      "Upload to iCloud has not finished yet — do not delete the app now. Connect to the internet and wait until it says the backup is complete."),
                  systemImage: "exclamationmark.icloud.fill")
                .font(.caption.bold()).foregroundStyle(Theme.warning)
            if !detail.isEmpty {
                Text(pendingText(detail)).font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .synced(let date):
            Label(l.s("اكتمل النسخ إلى iCloud ✓ ", "Backup to iCloud complete ✓ ")
                  + date.formatted(date: .abbreviated, time: .shortened),
                  systemImage: "checkmark.icloud.fill")
                .font(.subheadline.bold()).foregroundStyle(.green)
        case .unavailable(let reason):
            Label((reason == "signed-out"
                   ? l.s("iCloud غير متاح: سجّل دخولك بحساب Apple وفعّل iCloud Drive من إعدادات iPhone، ثم أعد المحاولة.",
                         "iCloud unavailable: sign in with your Apple Account and enable iCloud Drive in iPhone Settings, then try again.")
                   : l.s("حاوية iCloud الخاصة بالتطبيق غير جاهزة بعد. أعد المحاولة بعد دقيقة، وإذا استمرت أخبرنا.",
                         "The app's iCloud container is not ready yet. Try again in a minute; if it persists, tell us."))
                  + " [\(reason)]",
                  systemImage: "icloud.slash.fill")
                .font(.caption).foregroundStyle(Theme.danger)
        case .failed(let reason):
            Label(l.s("فشل النسخ هذه المرة. ملفاتك على الجهاز لم تُمس، وسنعيد المحاولة تلقائياً.",
                      "Backup failed this time. Files on this device are untouched and we will retry automatically.")
                  + " [\(reason)]",
                  systemImage: "exclamationmark.icloud.fill")
                .font(.caption).foregroundStyle(Theme.danger)
        }
    }
}

struct PaywallView: View {
    let l: L
    @EnvironmentObject var subscriptions: SubscriptionService
    @Environment(\.dismiss) var dismiss
    @State private var buying: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "crown.fill").font(.system(size: 48))
                        .foregroundStyle(Theme.warning)
                    Text("PAXDOC Plus / Pro").font(.title.bold())
                    featureList
                    if subscriptions.products.isEmpty {
                        ProgressView(l.s("جارٍ تحميل الأسعار من App Store…",
                                         "Loading prices from the App Store…"))
                        Text(l.s("إذا لم تظهر الأسعار فالمنتجات لم تُفعّل بعد في App Store Connect.",
                                 "If prices don't appear, products aren't active in App Store Connect yet."))
                            .font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    ForEach(subscriptions.products, id: \.id) { product in
                        Button {
                            buying = product.id
                            Task {
                                _ = await subscriptions.purchase(product)
                                buying = nil
                                if subscriptions.tier != .free { dismiss() }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(product.displayName).bold()
                                    Text(product.description).font(.caption).opacity(0.8)
                                }
                                Spacer()
                                if buying == product.id { ProgressView() }
                                else { Text(product.displayPrice).bold() }
                            }.padding(16).card()
                        }.buttonStyle(.plain)
                    }
                    Button(l.s("استعادة المشتريات", "Restore Purchases")) {
                        Task { await subscriptions.restore() }
                    }
                    Text(l.s("اشتراك يتجدد تلقائياً حتى الإلغاء من إعدادات App Store. ملفاتك لا تُحذف عند انتهاء الاشتراك.",
                             "Auto-renewing subscription until cancelled in App Store settings. Your files are never deleted when a subscription ends."))
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if let error = subscriptions.lastError {
                        Text(error).font(.caption).foregroundStyle(Theme.danger)
                    }
                }.padding(20)
            }
            .navigationTitle(l.s("الاشتراكات", "Subscriptions"))
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button(l.s("إغلاق", "Close")) { dismiss() } } }
            .task { await subscriptions.load() }
        }
    }
    private var featureList: some View {
        VStack(alignment: .leading, spacing: 8) {
            row(l.s("مجاني: 20 مسحة شهرياً، PDF أساسي، OCR، تنظيم وبحث",
                    "Free: 20 scans/month, basic PDF, OCR, organize & search"))
            row(l.s("Plus: مسح غير محدود، تعليق وتوقيع، تحويل وضغط متقدم",
                    "Plus: unlimited scanning, annotate & sign, convert & compress"))
            row(l.s("Pro: كل Plus + مقارنة مستندات ودرع ذكي واستخراج فواتير",
                    "Pro: all Plus + compare, sensitive shield, invoice extraction"))
        }.card()
    }
    private func row(_ text: String) -> some View {
        Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.navy)
            .font(.subheadline)
    }
}

struct LegalView: View {
    let l: L; let privacy: Bool
    var body: some View {
        ScrollView {
            Text(privacy ? privacyText : termsText)
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        }.navigationTitle(privacy ? l.s("سياسة الخصوصية", "Privacy Policy")
                                   : l.s("شروط الاستخدام", "Terms of Use"))
    }
    private var privacyText: String {
        l.s("""
        سياسة خصوصية PAXDOC

        • يعمل التطبيق على جهازك. لا حساب عندنا، ولا خادم منّا، ولا نستلم ملفاتك أبداً.
        • النسخ الاحتياطي في iCloud يعمل تلقائياً: تُنسخ مستنداتك إلى iCloud الخاص بك أنت حتى ترجع بعد حذف التطبيق وإعادة تثبيته، ويمكنك إطفاؤه من الإعدادات فتبقى داخل التطبيق فقط وتُحذف بحذفه.
        • المستندات والصور والنصوص المستخرجة تُحفظ داخل مساحة التطبيق الخاصة على جهازك.
        • المسح ومعالجة الصور وOCR تتم محلياً باستخدام مكتبات Apple على الجهاز.
        • لا نجمع محتويات مستنداتك ولا نستخدمها للإعلانات أو التحليلات.
        • الصلاحيات تُطلب عند الحاجة فقط: الكاميرا للمسح، الصور للاستيراد، الإشعارات للتذكيرات، بصمة الوجه للقفل.
        • الاشتراكات تُدار عبر Apple؛ لا نرى بيانات بطاقتك.
        • مشاركة أي ملف تتم فقط عندما تختار أنت المشاركة عبر نظام iOS.
        • حذف المستند من سلة المحذوفات نهائياً يزيله من الجهاز.
        • لا ندّعي حماية مطلقة؛ حماية جهازك برمز وبصمة مسؤوليتك أيضاً.
        """, """
        PAXDOC Privacy Policy

        • The app works on your device. No account with us, no server of ours, and we never receive your files.
        • iCloud backup is automatic: your documents are copied to your own iCloud so they return after deleting and reinstalling the app. You can turn it off in Settings; then they stay only inside the app and are deleted with it.
        • Documents, images and extracted text are stored in the app's private space on your device.
        • Scanning, image processing and OCR run locally using Apple frameworks on-device.
        • We do not collect your document contents or use them for ads or analytics.
        • Permissions are requested only when needed: camera for scanning, photos for import, notifications for reminders, Face ID for locking.
        • Subscriptions are managed by Apple; we never see your card details.
        • A file is shared only when you choose to share it through iOS.
        • Permanently deleting from Trash removes a document from the device.
        • We do not claim absolute protection; securing your device with a passcode/biometrics is also your responsibility.
        """)
    }
    private var termsText: String {
        l.s("""
        شروط استخدام PAXDOC

        • التطبيق أداة لمسح وإدارة مستنداتك الشخصية والعملية على جهازك.
        • أنت مسؤول عن مشروعية المستندات التي تمسحها وتشاركها.
        • التوقيع المرسوم داخل PDF ليس توقيعاً رقمياً موثقاً أو معتمداً قانونياً ما لم ينص القانون المحلي على غير ذلك.
        • دقة OCR واستخراج البيانات ليست مضمونة 100%؛ راجع النتائج قبل الاعتماد عليها.
        • الاشتراكات تتجدد تلقائياً عبر Apple حتى الإلغاء، وتُدار من إعدادات App Store.
        • لا تُحذف ملفاتك عند انتهاء الاشتراك؛ تبقى المزايا المجانية متاحة.
        • يُقدَّم التطبيق كما هو دون ضمان ملاءمته لغرض قانوني محدد.
        """, """
        PAXDOC Terms of Use

        • The app is a tool to scan and manage your personal and work documents on your device.
        • You are responsible for the legality of documents you scan and share.
        • A drawn signature in a PDF is not a certified or legally accredited digital signature unless local law says otherwise.
        • OCR and data extraction accuracy is not guaranteed; review results before relying on them.
        • Subscriptions auto-renew through Apple until cancelled and are managed in App Store settings.
        • Your files are not deleted when a subscription ends; free features remain available.
        • The app is provided as-is without warranty of fitness for a specific legal purpose.
        """)
    }
}

struct HelpView: View {
    let l: L
    var body: some View {
        List {
            Section(l.s("كيف أمسح مستنداً؟", "How do I scan?")) {
                Text(l.s("اضغط زر المسح، اختر الوضع، ووجّه الكاميرا للورقة. يكتشف التطبيق الحواف تلقائياً، ثم راجع الصفحات وعدّل الفلاتر واحفظ.",
                         "Tap Scan, choose a mode, point at the page. Edges are detected automatically; then review pages, adjust filters and save."))
            }
            Section(l.s("هل يحتاج التطبيق إنترنت؟", "Does it need internet?")) {
                Text(l.s("لا. المسح وOCR والتحرير والبحث والتذكيرات تعمل دون اتصال. الإنترنت لازم فقط للاشتراكات عبر Apple.",
                         "No. Scanning, OCR, editing, search and reminders work offline. Internet is only needed for Apple subscriptions."))
            }
            Section(l.s("أين تُحفظ ملفاتي؟", "Where are my files?")) {
                Text(l.s("داخل التطبيق على جهازك. فعّل «النسخ الاحتياطي في iCloud الخاص بك» من الإعدادات حتى ترجع ملفاتك إذا حذفت التطبيق وأعدت تثبيته؛ بدونه حذف التطبيق يحذف ملفاتك نهائياً.",
                         "Inside the app on your device. Turn on “Backup to your own iCloud” in Settings so your files return if you delete and reinstall the app; without it, deleting the app deletes your files permanently."))
            }
            Section(l.s("الدعم", "Support")) {
                Link(l.s("مراسلة الدعم", "Email Support"),
                     destination: URL(string: "mailto:abotbr9@gmail.com?subject=PAXDOC")!)
            }
        }.navigationTitle(l.s("المساعدة والدعم", "Help & Support"))
    }
}
