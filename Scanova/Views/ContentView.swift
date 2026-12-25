import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var security: SecurityService
    @AppStorage("scanova.language") private var language = "ar"
    @AppStorage("scanova.onboarded") private var onboarded = false
    @AppStorage(ICloudBackup.noticeShownKey) private var icloudNoticeShown = false
    @State private var tab = 0
    @State private var showScanner = false
    @State private var splashDone = false
    private var l: L { L(ar: language == "ar") }

    var body: some View {
        ZStack {
            if !splashDone {
                SplashView().onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                        withAnimation { splashDone = true }
                    }
                }
            } else if !onboarded {
                OnboardingView(l: l) { onboarded = true; icloudNoticeShown = true }
            } else if security.isLocked {
                LockView(l: l)
            } else {
                mainTabs
            }
        }
    }

    private var mainTabs: some View {
        TabView(selection: $tab) {
            DashboardView(l: l, openScanner: { showScanner = true }, goTab: { tab = $0 })
                .tabItem { Label(l.s("الرئيسية", "Home"), systemImage: "house.fill") }.tag(0)
            DocumentsView(l: l)
                .tabItem { Label(l.s("المستندات", "Documents"), systemImage: "folder.fill") }.tag(1)
            Color.clear
                .tabItem { Label(l.s("مسح", "Scan"), systemImage: "doc.viewfinder.fill") }.tag(2)
            ToolsView(l: l)
                .tabItem { Label(l.s("الأدوات", "Tools"), systemImage: "wrench.and.screwdriver.fill") }.tag(3)
            SettingsView(l: l)
                .tabItem { Label(l.s("الإعدادات", "Settings"), systemImage: "gearshape.fill") }.tag(4)
        }
        .tint(Theme.navy)
        .onChange(of: tab) { _, new in
            if new == 2 { showScanner = true; tab = 0 }
        }
        .fullScreenCover(isPresented: $showScanner) {
            ScannerFlowView(l: l)
        }
        .sheet(isPresented: Binding(
            get: { onboarded && !icloudNoticeShown },
            set: { if !$0 { icloudNoticeShown = true } })) {
            ICloudNoticeView(l: l) { icloudNoticeShown = true }
        }
    }
}

struct SplashView: View {
    @State private var scale: CGFloat = 0.85
    var body: some View {
        ZStack {
            Theme.gradient.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "doc.viewfinder.fill")
                    .font(.system(size: 84)).foregroundStyle(.white)
                Text("PAXDOC").font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(.white).tracking(4)
            }.scaleEffect(scale)
        }
        .onAppear { withAnimation(.spring(duration: 0.7)) { scale = 1 } }
    }
}

struct OnboardingView: View {
    let l: L; var done: () -> Void
    @EnvironmentObject var store: DocumentStore
    @State private var page = 0
    private var slides: [(String, String, String)] {
        [( "doc.viewfinder", l.s("امسح مستنداتك باحترافية", "Scan professionally"),
           l.s("اكتشاف تلقائي للحواف وتصحيح منظور وتحسين صورة على جهازك.",
               "Auto edge detection, perspective correction and enhancement on-device.")),
         ("lock.shield", l.s("حرر ملفاتك واحمِها", "Edit and protect"),
           l.s("محرر PDF وتوقيع وقفل ببصمة الوجه وحجب المعلومات الحساسة.",
               "PDF editor, signatures, Face ID lock and sensitive-data redaction.")),
         ("folder.fill", l.s("كل مستنداتك في مكان واحد", "Everything in one place"),
           l.s("تنظيم وبحث شامل وتذكيرات، دون حساب ودون إنترنت.",
               "Organize, search and get reminders — no account, no internet needed."))]
    }
    var body: some View {
        VStack(spacing: 24) {
            TabView(selection: $page) {
                ForEach(Array(slides.enumerated()), id: \.offset) { i, slide in
                    VStack(spacing: 18) {
                        Image(systemName: slide.0).font(.system(size: 76)).foregroundStyle(Theme.navy)
                        Text(slide.1).font(.title.bold()).multilineTextAlignment(.center)
                        Text(slide.2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(32).tag(i)
                }
                // Final slide: the iCloud choice, impossible to miss.
                ScrollView {
                    VStack(spacing: 18) {
                        Image(systemName: "icloud.fill")
                            .font(.system(size: 64)).foregroundStyle(Theme.navy)
                        Text(l.s("احمِ ملفاتك من الحذف", "Protect your files from deletion"))
                            .font(.title.bold()).multilineTextAlignment(.center)
                        if store.hasCloudBackup && !store.icloudEnabled {
                            Text(l.s("وجدنا نسخة احتياطية سابقة في iCloud الخاص بك. فعّل الخيار التالي لاسترجاع ملفاتك.",
                                     "We found an earlier backup in your iCloud. Turn on the option below to bring your files back."))
                                .font(.subheadline.bold()).foregroundStyle(.green)
                                .multilineTextAlignment(.center)
                        }
                        ICloudBackupCard(l: l)
                            .padding(16)
                            .background(RoundedRectangle(cornerRadius: 16)
                                .fill(Color.secondary.opacity(0.08)))
                    }.padding(24)
                }.tag(3)
            }.tabViewStyle(.page)
            PrimaryButton(title: page == 3 ? l.s("ابدأ الآن", "Get Started") : l.s("التالي", "Next"),
                          icon: "arrow.forward") {
                if page < 3 { withAnimation { page += 1 } } else { done() }
            }.padding(.horizontal, 24)
            Button(l.s("تخطي", "Skip")) { done() }.foregroundStyle(.secondary)
                .padding(.bottom, 16)
        }
    }
}


/// One-time, unmissable notice: deleting the app deletes local files
/// unless the optional iCloud backup (user's own account) is on.
struct ICloudNoticeView: View {
    let l: L
    var done: () -> Void
    @EnvironmentObject var store: DocumentStore
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "icloud.fill")
                    .font(.system(size: 60)).foregroundStyle(Theme.navy)
                Text(l.s("انتبه: ملفاتك قد تُحذف مع التطبيق",
                         "Important: your files can be deleted with the app"))
                    .font(.title2.bold()).multilineTextAlignment(.center)
                Text(l.s("إذا حذفت PAXDOC تُحذف مستنداته معه نهائياً. فعّل النسخ الاحتياطي الاختياري في iCloud الخاص بك حتى ترجع ملفاتك بعد إعادة التثبيت. النسخة في حسابك أنت، ولا خادم منّا ولا نستلم ملفاتك.",
                         "If you delete PAXDOC, its documents are deleted with it permanently. Turn on the optional backup to your own iCloud so your files return after reinstalling. The copy lives in your account; we have no server and never receive your files."))
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
                ICloudBackupCard(l: l)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 16)
                        .fill(Color.secondary.opacity(0.08)))
                PrimaryButton(title: l.s("فهمت، أكمل", "Got it, continue"),
                              icon: "checkmark") { done() }
            }.padding(24)
        }
        .interactiveDismissDisabled()
    }
}

struct LockView: View {
    let l: L
    @EnvironmentObject var security: SecurityService
    @State private var code = ""
    @State private var wrong = false
    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.shield.fill").font(.system(size: 64)).foregroundStyle(Theme.navy)
            Text(l.s("PAXDOC مقفل", "PAXDOC is locked")).font(.title2.bold())
            if security.hasPasscode {
                SecureField(l.s("رمز الدخول", "Passcode"), text: $code)
                    .keyboardType(.numberPad).multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder).frame(width: 200)
                if wrong { Text(l.s("رمز غير صحيح", "Wrong passcode")).foregroundStyle(Theme.danger) }
                PrimaryButton(title: l.s("فتح", "Unlock"), icon: "lock.open") {
                    if security.verifyPasscode(code) { security.isLocked = false }
                    else { wrong = true; code = "" }
                }.padding(.horizontal, 40)
            }
            Button {
                Task { _ = await security.unlockWithBiometrics(
                    reason: l.s("فتح PAXDOC", "Unlock PAXDOC")) }
            } label: {
                Label(l.s("فتح ببصمة الوجه", "Unlock with Face ID"), systemImage: "faceid")
                    .font(.headline)
            }
        }.padding(32)
        .task { _ = await security.unlockWithBiometrics(reason: l.s("فتح PAXDOC", "Unlock PAXDOC")) }
    }
}
