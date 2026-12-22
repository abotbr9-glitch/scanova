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
                    Text(l.s("الملفات محفوظة داخل التطبيق على جهازك فقط. لا رفع تلقائي للسحابة.",
                             "Files are stored inside the app on your device only. No automatic cloud upload."))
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
        case .plus: return "SCANOVA Plus"
        case .pro: return "SCANOVA Pro"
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
                    Text("SCANOVA Plus / Pro").font(.title.bold())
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
        سياسة خصوصية SCANOVA

        • يعمل التطبيق بالكامل على جهازك. لا حساب، ولا خادم، ولا رفع تلقائي لملفاتك.
        • المستندات والصور والنصوص المستخرجة تُحفظ داخل مساحة التطبيق الخاصة على جهازك.
        • المسح ومعالجة الصور وOCR تتم محلياً باستخدام مكتبات Apple على الجهاز.
        • لا نجمع محتويات مستنداتك ولا نستخدمها للإعلانات أو التحليلات.
        • الصلاحيات تُطلب عند الحاجة فقط: الكاميرا للمسح، الصور للاستيراد، الإشعارات للتذكيرات، بصمة الوجه للقفل.
        • الاشتراكات تُدار عبر Apple؛ لا نرى بيانات بطاقتك.
        • مشاركة أي ملف تتم فقط عندما تختار أنت المشاركة عبر نظام iOS.
        • حذف المستند من سلة المحذوفات نهائياً يزيله من الجهاز.
        • لا ندّعي حماية مطلقة؛ حماية جهازك برمز وبصمة مسؤوليتك أيضاً.
        """, """
        SCANOVA Privacy Policy

        • The app works entirely on your device. No account, no server, no automatic upload of your files.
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
        شروط استخدام SCANOVA

        • التطبيق أداة لمسح وإدارة مستنداتك الشخصية والعملية على جهازك.
        • أنت مسؤول عن مشروعية المستندات التي تمسحها وتشاركها.
        • التوقيع المرسوم داخل PDF ليس توقيعاً رقمياً موثقاً أو معتمداً قانونياً ما لم ينص القانون المحلي على غير ذلك.
        • دقة OCR واستخراج البيانات ليست مضمونة 100%؛ راجع النتائج قبل الاعتماد عليها.
        • الاشتراكات تتجدد تلقائياً عبر Apple حتى الإلغاء، وتُدار من إعدادات App Store.
        • لا تُحذف ملفاتك عند انتهاء الاشتراك؛ تبقى المزايا المجانية متاحة.
        • يُقدَّم التطبيق كما هو دون ضمان ملاءمته لغرض قانوني محدد.
        """, """
        SCANOVA Terms of Use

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
                Text(l.s("داخل التطبيق على جهازك فقط. شاركها أو صدّرها إلى Files متى شئت.",
                         "Inside the app on your device only. Share or export to Files anytime."))
            }
            Section(l.s("الدعم", "Support")) {
                Link(l.s("مراسلة الدعم", "Email Support"),
                     destination: URL(string: "mailto:abotbr9@gmail.com?subject=SCANOVA")!)
            }
        }.navigationTitle(l.s("المساعدة والدعم", "Help & Support"))
    }
}
