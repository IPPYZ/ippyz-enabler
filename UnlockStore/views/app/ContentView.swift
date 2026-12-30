//
//  ContentView.swift
//  UnlockStore
//

import Combine
import Network
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var mgr: UnlockStoreManager
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var netMonitor = NetworkMonitor()
    @AppStorage("unlockstore_lang") private var lang: String = {
        let preferred = Locale.preferredLanguages.first ?? "en"
        if preferred.hasPrefix("zh-Hant") || preferred.hasPrefix("zh-TW") || preferred.hasPrefix("zh-HK") {
            return "zh-Hant"
        }
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return UnlockStoreLanguage.allCases.contains(where: { $0.rawValue == code }) ? code : "en"
    }()
    @AppStorage("unlockstore_notes_expanded") private var notesExpanded: Bool = true
    @AppStorage("unlockstore_accent") private var accentTheme: String = "blue"
    @AppStorage("unlockstore_pinned_stores") private var pinnedStoresRaw: String = ""

    @State private var fetchingProfile: Bool = false
    @State private var profileError: String? = nil
    @State private var meRunning: Bool = false
    @State private var meStatus: String = ""
    @State private var regionFailed: Bool = false
    @State private var meError: String? = nil
    @State private var showAbout: Bool = false
    @State private var showAltStoreSources: Bool = false
    @State private var autoRunning: Bool = false
    @State private var stepsExpanded: Bool = true
    @State private var elapsedSeconds: Int = 0
    @State private var availableUpdateTag: String? = nil
    @State private var availableUpdateURL: URL? = nil
    @State private var updateBannerDismissed: Bool = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let maxAttempts = 2
    private var isAr: Bool { lang == "ar" }

    init() {
        globallogger.capture()
    }

    private func t(_ ar: String, _ en: String) -> String {
        if lang == "ar" { return ar }
        if lang == "en" { return en }
        return L10n.translate(en: en, lang: lang)
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func notifyHaptic(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    private var completedSteps: Int {
        var count = 0
        if mgr.dsready { count += 1 }
        if mgr.rcready && mgr.sbProc?.isBroken != true { count += 1 }
        if mgr.eligibilitystate == true { count += 1 }
        if mgr.eu1progress + mgr.eu2progress >= 2.0 { count += 1 }
        return count
    }

    private var anyStepBusy: Bool {
        mgr.dsrunning || mgr.rcrunning || mgr.sceneTransitioning || meRunning || autoRunning || fetchingProfile
    }

    private var accent: Color {
        switch accentTheme {
        case "purple": return Color(red: 0.69, green: 0.32, blue: 0.87)
        case "green": return Color(red: 0.19, green: 0.82, blue: 0.35)
        case "orange": return Color(red: 1.0, green: 0.58, blue: 0.0)
        case "pink": return Color(red: 1.0, green: 0.22, blue: 0.48)
        default: return Color(red: 0.04, green: 0.52, blue: 1.0) // iOS System Blue (#0A84FF)
        }
    }
    private let successGreen = Color(red: 0.19, green: 0.82, blue: 0.35) // iOS System Green (#30D158)
    private let surfaceColor = Color(red: 0.11, green: 0.11, blue: 0.12) // #1C1C1E
    private let separatorColor = Color.white.opacity(0.08)

    private var pinnedStores: Set<String> {
        Set(pinnedStoresRaw.split(separator: ",").map(String.init))
    }

    private func togglePinnedStore(_ name: String) {
        var set = pinnedStores
        if set.contains(name) {
            set.remove(name)
        } else {
            set.insert(name)
        }
        pinnedStoresRaw = set.sorted().joined(separator: ",")
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            RadialGradient(
                colors: [accent.opacity(0.14), Color.clear],
                center: .top,
                startRadius: 10,
                endRadius: 340
            )
            .frame(height: 280)
            .ignoresSafeArea()
            .allowsHitTesting(false)

            ScrollViewReader { scrollProxy in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        headerBar
                            .id("top")

                        if let tag = availableUpdateTag, let url = availableUpdateURL, !updateBannerDismissed {
                            updateBanner(tag: tag, url: url)
                        }

                        activationSection(scrollProxy: scrollProxy)
                        notesSection
                        marketplacesSection
                            .id("marketplaces")
                        creatorFooter
                    }
                    .frame(maxWidth: 580)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 18)
                    .padding(.bottom, 34)
                    .animation(.spring(response: 0.35, dampingFraction: 0.84), value: completedSteps)
                }
                .refreshable {
                    await refreshStateAsync()
                }
                .onChange(of: completedSteps) { newValue in
                    if newValue > 0 {
                        notifyHaptic(.success)
                    }
                    if newValue == 4 {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            stepsExpanded = false
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                scrollProxy.scrollTo("marketplaces", anchor: .top)
                            }
                        }
                    } else if newValue < 4 && !stepsExpanded {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            stepsExpanded = true
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.layoutDirection, isAr ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $showAbout) {
            AboutSheetView(
                isAr: isAr,
                lang: lang,
                surfaceColor: surfaceColor,
                separatorColor: separatorColor,
                accent: accent,
                successGreen: successGreen,
                logsText: mgr.log,
                onResetSteps: resetStepUIState
            )
            .environment(\.layoutDirection, isAr ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: $showAltStoreSources) {
            AltStoreSourcesSheetView(
                isAr: isAr,
                lang: lang,
                surfaceColor: surfaceColor,
                separatorColor: separatorColor,
                accent: accent,
                successGreen: successGreen
            )
            .environment(\.layoutDirection, isAr ? .rightToLeft : .leftToRight)
        }
        .onReceive(timer) { _ in
            if anyStepBusy {
                elapsedSeconds += 1
            } else if elapsedSeconds != 0 {
                elapsedSeconds = 0
            }
        }
        .onChange(of: anyStepBusy) { busy in
            UIApplication.shared.isIdleTimerDisabled = busy
            if busy {
                elapsedSeconds = 0
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                offsets_init()
                mgr.profileReady = lara_profile_ready()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onAppear {
            if !mgr.profileReady && !fetchingProfile {
                fetchSignedProfile()
            }
            checkSilentUpdate()
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("UnlockStore")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.4)
                    .foregroundColor(.white)
                Text(t("تفعيل المتاجر البديلة للأيفون", "Alternative Marketplace Enabler"))
                    .font(.subheadline)
                    .foregroundColor(Color.white.opacity(0.55))

                HStack(spacing: 6) {
                    Circle()
                        .fill(mgr.profileReady ? successGreen : Color.orange)
                        .frame(width: 6, height: 6)
                    Text("\(UIDevice.current.model) • iOS \(UIDevice.current.systemVersion)")
                        .font(.caption2.weight(.medium))
                        .foregroundColor(Color.white.opacity(0.42))

                    Text("•")
                        .font(.caption2)
                        .foregroundColor(Color.white.opacity(0.25))

                    HStack(spacing: 3) {
                        Image(systemName: !netMonitor.isConnected ? "wifi.slash" : (netMonitor.isVPNActive ? "lock.shield.fill" : "shield"))
                            .font(.system(size: 9, weight: .bold))
                        Text(!netMonitor.isConnected
                             ? t("بدون نت", "Offline")
                             : (netMonitor.isVPNActive ? t("VPN متصل", "VPN On") : t("بدون VPN", "No VPN")))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundColor(!netMonitor.isConnected ? .orange : (netMonitor.isVPNActive ? successGreen : Color.white.opacity(0.42)))
                }
                .padding(.top, 1)
            }

            Spacer()

            HStack(spacing: 8) {
                Menu {
                    ForEach(UnlockStoreLanguage.allCases) { item in
                        Button {
                            haptic(.light)
                            withAnimation(.easeInOut(duration: 0.18)) {
                                lang = item.rawValue
                            }
                        } label: {
                            if lang == item.rawValue {
                                Label(item.displayName, systemImage: "checkmark")
                            } else {
                                Text(item.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe")
                            .font(.system(size: 13, weight: .semibold))
                        Text((UnlockStoreLanguage(rawValue: lang) ?? .en).shortCode)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .liquidGlass(in: Capsule())
                }
                .buttonStyle(TactileButtonStyle())

                Button {
                    haptic(.light)
                    showAbout = true
                } label: {
                    Image(systemName: "info")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                        .liquidGlass(in: Circle())
                }
                .buttonStyle(TactileButtonStyle())
                .accessibilityLabel(t("حول التطبيق", "About"))
            }
        }
    }

    private func updateBanner(tag: String, url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.app.fill")
                .font(.subheadline)
                .foregroundColor(accent)
            Text(t("تحديث جديد متاح: \(tag)", "Update: \(tag)"))
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
            Spacer()
            Link(destination: url) {
                Text(t("تحميل", "Download"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlass(in: Capsule(), tint: accent)
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    updateBannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(Color.white.opacity(0.45))
                    .padding(4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(surfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.35), lineWidth: 0.75)
        )
    }

    private var liveGuideText: String {
        if anyStepBusy {
            return t(
                "جاري التفعيل... اترك التطبيق مفتوحاً ولا تقفله",
                "Activating... keep UnlockStore open"
            )
        }
        if regionFailed {
            return t(
                "افتح أي متجر واضغط Download الأخضر ثم ارجع واضغط إعادة",
                "Open any store, tap green Download, then return and tap Retry"
            )
        }
        if completedSteps == 4 {
            return t(
                "ممتاز! اختر متجرك بالأسفل، واترك التطبيق في الخلفية أثناء التثبيت",
                "Awesome! Choose your store below and keep UnlockStore in background"
            )
        }
        return t(
            "اضغط «تفعيل الكل تلقائياً» وانتظر حتى تكتمل الخطوات",
            "Tap Enable All Automatically and wait until all steps finish"
        )
    }

    // MARK: - Activation Section

    private func activationSection(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                haptic(.light)
                withAnimation(.easeInOut(duration: 0.22)) {
                    stepsExpanded.toggle()
                }
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(completedSteps == 4
                         ? t("جاهز للتثبيت", "Ready")
                         : t("التفعيل", "Activation"))
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(completedSteps == 4 ? successGreen : Color.white.opacity(0.55))
                        .textCase(.uppercase)
                    Spacer()
                    Text("\(completedSteps)/4")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundColor(completedSteps == 4 ? successGreen : Color.white.opacity(0.55))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Color.white.opacity(0.4))
                        .rotationEffect(.degrees(stepsExpanded ? 0 : -90))
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { idx in
                    Capsule()
                        .fill(idx < completedSteps
                              ? (completedSteps == 4 ? successGreen : accent)
                              : Color.white.opacity(0.10))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 4)

            HStack(spacing: 8) {
                Image(systemName: completedSteps == 4 ? "checkmark.seal.fill" : (regionFailed ? "exclamationmark.circle.fill" : "sparkles"))
                    .font(.caption)
                    .foregroundColor(completedSteps == 4 ? successGreen : (regionFailed ? .orange : accent))
                Text(liveGuideText)
                    .font(.caption)
                    .foregroundColor(Color.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if anyStepBusy {
                    Text("\(elapsedSeconds)s")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundColor(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.16))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(surfaceColor.opacity(0.85))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(separatorColor, lineWidth: 0.75)
            )

            if completedSteps == 4 {
                HStack(spacing: 8) {
                    Button {
                        haptic(.light)
                        withAnimation(.easeInOut(duration: 0.3)) {
                            scrollProxy.scrollTo("marketplaces", anchor: .top)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.subheadline)
                            Text(t("المتاجر", "Marketplaces"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .liquidGlass(in: Capsule(), tint: successGreen)
                    }
                    .buttonStyle(TactileButtonStyle())

                    Button {
                        haptic(.medium)
                        mgr.eu1progress = 0.0
                        mgr.eu2progress = 0.0
                        withAnimation(.easeInOut(duration: 0.2)) {
                            stepsExpanded = true
                        }
                        runRegionSpoofSequential()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.bold))
                            Text(t("تنشيط التثبيت", "Re-activate"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .liquidGlass(in: Capsule(), tint: accent)
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(anyStepBusy)
                }
            } else if !isdebugged() {
                Button {
                    haptic(.medium)
                    startAutoRun()
                } label: {
                    HStack(spacing: 8) {
                        if autoRunning {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white)
                        } else {
                            Image(systemName: "bolt.fill")
                                .font(.subheadline)
                        }
                        Text(autoRunning
                             ? "\(t("جاري التفعيل التلقائي...", "Running Activation...")) (\(elapsedSeconds)s)"
                             : t("تفعيل الكل تلقائياً (1 ← 4)", "Enable All Automatically"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .liquidGlass(in: Capsule(), tint: accent)
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(anyStepBusy)
                .opacity(anyStepBusy && !autoRunning ? 0.55 : 1.0)
            }

            if let profileError {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundColor(.orange)
                    Text(profileError)
                        .font(.caption)
                        .foregroundColor(.orange)
                    Spacer()
                    Button(t("إعادة", "Retry")) {
                        haptic(.light)
                        fetchSignedProfile()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundColor(accent)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.orange.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if isdebugged() {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(.orange)
                    Text(t("غير متاح أثناء اتصال المصحح (Debugger).", "Not available while a debugger is attached."))
                        .font(.caption)
                        .foregroundColor(.orange)
                }
                .padding(.horizontal, 4)
            }

            if stepsExpanded {
                VStack(spacing: 0) {
                    step1Row
                    rowDivider
                    step2Row
                    rowDivider
                    step3Row
                    rowDivider
                    step4Row
                }
                .background(surfaceColor)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(completedSteps == 4 ? successGreen.opacity(0.28) : separatorColor, lineWidth: 0.75)
                )
                .transition(.opacity)
            }
        }
    }

    // MARK: - Notes Section

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                haptic(.light)
                withAnimation(.easeInOut(duration: 0.22)) {
                    notesExpanded.toggle()
                }
            } label: {
                HStack {
                    Text(t("ملاحظات مهمة", "Important Notes"))
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(Color.white.opacity(0.55))
                        .textCase(.uppercase)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(Color.white.opacity(0.4))
                        .rotationEffect(.degrees(notesExpanded ? 0 : -90))
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if notesExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    noteRow(
                        icon: "arrow.clockwise.circle",
                        color: .orange,
                        lead: t("إعادة التشغيل:", "Reboots:"),
                        text: t(
                            "طبيعية ولا تضر الجهاز؛ إذا طفى أعد المحاولة بعد التشغيل.",
                            "Harmless if it happens; just retry after booting."
                        )
                    )
                    noteRow(
                        icon: "app.badge.checkmark",
                        color: accent,
                        lead: t("الخلفية:", "Background:"),
                        text: t(
                            "اترك التطبيق مفتوحاً في الخلفية ولا تغلقه أثناء التثبيت.",
                            "Keep UnlockStore open in the background while installing."
                        )
                    )
                    noteRow(
                        icon: "tray.and.arrow.down",
                        color: successGreen,
                        lead: t("متى يُستخدم:", "When needed:"),
                        text: t(
                            "لتثبيت المتاجر والتطبيقات الجديدة فقط؛ بعدها تعمل بدون الخطوات.",
                            "Only for installing stores/new apps; installed apps keep working."
                        )
                    )
                }
                .padding(14)
                .background(surfaceColor)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(separatorColor, lineWidth: 0.75)
                )
                .transition(.opacity)
            }
        }
    }

    private func noteRow(icon: String, color: Color, lead: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 20)
                .padding(.top, 1)
            (Text(lead).fontWeight(.semibold).foregroundColor(.white) + Text(" ") + Text(text).foregroundColor(Color.white.opacity(0.72)))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(separatorColor)
            .frame(height: 0.5)
            .padding(.leading, 56)
    }

    private var step1Row: some View {
        let done = mgr.dsready
        let busy = mgr.dsrunning
        let failed = mgr.dsattempted && mgr.dsfailed
        let canRun = !done && !busy && !isdebugged() && mgr.profileReady

        return stepRow(
            number: "1",
            title: t("تهيئة النواة", "Initialize Core"),
            subtitle: !mgr.profileReady && !done && !busy
                ? t("مطلوب ملف التعريف للجهاز", "Device profile required")
                : (busy
                   ? "\(Int(mgr.dsprogress * 100))% \(mgr.dsstatus)"
                   : (done ? t("مكتمل", "Completed") : t("تحضير صلاحيات النظام", "Prepare core environment"))),
            isDone: done,
            isBusy: busy,
            isFailed: failed,
            isEnabled: canRun,
            buttonTitle: failed ? t("إعادة", "Retry") : t("تشغيل", "Start"),
            errorText: (!done && !busy && failed && !mgr.dsstatus.isEmpty) ? mgr.dsstatus : nil
        ) {
            offsets_init()
            mgr.profileReady = lara_profile_ready()
            mgr.run()
        } extraContent: {
            if busy {
                Button {
                    mgr.cancelRun()
                } label: {
                    Text(t("إلغاء", "Cancel"))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.red)
                }
                .buttonStyle(TactileButtonStyle())
                .padding(.top, 2)
            } else if !mgr.profileReady && !done {
                Button {
                    fetchSignedProfile()
                } label: {
                    HStack(spacing: 6) {
                        if fetchingProfile { ProgressView().scaleEffect(0.75) }
                        Text(fetchingProfile
                             ? t("جاري جلب الملف...", "Fetching Profile...")
                             : t("جلب ملف التعريف", "Fetch Profile"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundColor(accent)
                }
                .buttonStyle(TactileButtonStyle())
                .disabled(fetchingProfile)
                .padding(.top, 2)
            }
        }
    }

    private var step2Row: some View {
        let broken = (mgr.sbProc?.isBroken == true)
        let done = mgr.rcready && !broken
        let busy = mgr.sceneTransitioning || mgr.rcrunning
        let failed = mgr.rcfailed || broken
        let canRun = mgr.dsready && !busy && !isdebugged() && (!mgr.rcready || broken)

        let errStr: String? = {
            if broken {
                return t("انقطعت الجلسة، أعد الربط.", "Session interrupted. Reconnect.")
            }
            if let e = mgr.rcLastError ?? mgr.sbProc?.lastError {
                return String(describing: e)
            }
            return nil
        }()

        return stepRow(
            number: "2",
            title: t("ربط النظام", "Connect System"),
            subtitle: busy
                ? (mgr.sceneTransitioning ? t("جاري الاستئناف...", "Resuming...") : t("جاري الربط...", "Connecting..."))
                : (done ? t("متصل", "Connected") : t("تجهيز الاتصال بالخدمات", "Attach to SpringBoard")),
            isDone: done,
            isBusy: busy,
            isFailed: failed,
            isEnabled: canRun,
            buttonTitle: broken ? t("إعادة ربط", "Reconnect") : (failed ? t("إعادة", "Retry") : t("ربط", "Connect")),
            errorText: errStr
        ) {
            if broken {
                mgr.rcdestroy()
            }
            mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
                if success {
                    mgr.logmsg("rc init succeeded!")
                    let pid = mgr.rccall(name: "getpid")
                    mgr.logmsg("remote getpid() returned: \(pid)")
                } else {
                    mgr.logmsg("rc init failed")
                    mgr.rcfailed = true
                }
            }
        }
    }

    private var step3Row: some View {
        let done = (mgr.eligibilitystate == true)
        let busy = meRunning && meStatus.hasPrefix("amsaccountsd")
        let failed = (mgr.eligibilitystate == false)
        let canRun = mgr.rcready && mgr.sbProc?.isBroken != true && !mgr.rcrunning && !meRunning && !done && !isdebugged()

        return stepRow(
            number: "3",
            title: t("تفعيل الأهلية", "Enable Eligibility"),
            subtitle: busy
                ? "\(t("جاري التفعيل", "Applying")) (\(meStatus))"
                : (done ? t("مفعّل", "Enabled") : t("فتح صلاحية تثبيت المتاجر", "Unlock marketplace eligibility")),
            isDone: done,
            isBusy: busy,
            isFailed: failed,
            isEnabled: canRun,
            buttonTitle: failed ? t("إعادة", "Retry") : t("تفعيل", "Enable"),
            errorText: (failed && meError != nil) ? meError : nil
        ) {
            runEligibilityStep(attempt: 1)
        }
    }

    private var step4Row: some View {
        let done = !meRunning && (mgr.eu1progress + mgr.eu2progress >= 2.0)
        let busy = meRunning && !meStatus.hasPrefix("amsaccountsd")
        let failed = !meRunning && regionFailed
        let canRun = mgr.rcready && mgr.sbProc?.isBroken != true && !mgr.rcrunning && !meRunning && !done && !isdebugged()

        let sub: String = {
            if busy {
                let stage = meStatus.contains("appstorecomponentsd") ? "2/2" : "1/2"
                return "\(t("جاري التطبيق", "Applying")) (\(stage))"
            }
            if done { return t("مفعّل", "Enabled") }
            if mgr.eu1progress >= 1.0 && !done {
                return t("اضغط لإكمال مكون المتجر", "Tap to complete store component")
            }
            return t("تفعيل المنطقة الأوروبية واليابانية", "Enable EU / JP store region")
        }()

        return stepRow(
            number: "4",
            title: t("تفعيل المتاجر", "Enable Stores"),
            subtitle: sub,
            isDone: done,
            isBusy: busy,
            isFailed: failed,
            isEnabled: canRun,
            buttonTitle: failed ? t("إعادة", "Retry") : t("تفعيل", "Enable"),
            errorText: (failed && meError != nil) ? meError : nil,
            action: {
                runRegionSpoofSequential()
            },
            extraContent: {
                if failed {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "lightbulb.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                            .padding(.top, 1)
                        Text(t(
                            "شغّل VPN على دولة أوروبية، أو افتح أي متجر بالأسفل (مثل AltStore PAL) واضغط زر Download الأخضر، ثم ارجع هنا واضغط «إعادة» في الخطوة 4 وبتضبط.",
                            "Turn on an EU VPN, or open any marketplace below (like AltStore PAL) and tap the green Download button, then return here and tap Retry on Step 4."
                        ))
                        .font(.caption2)
                        .foregroundColor(Color.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.orange.opacity(0.28), lineWidth: 0.75)
                    )
                    .padding(.top, 2)
                }
            }
        )
    }

    private func stepRow<Extra: View>(
        number: String,
        title: String,
        subtitle: String,
        isDone: Bool,
        isBusy: Bool,
        isFailed: Bool,
        isEnabled: Bool,
        buttonTitle: String,
        errorText: String?,
        action: @escaping () -> Void,
        @ViewBuilder extraContent: () -> Extra = { EmptyView() }
    ) -> some View {
        let isActiveOrDone = isDone || isBusy || isEnabled || isFailed

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(isDone
                              ? successGreen.opacity(0.16)
                              : (isFailed ? Color.red.opacity(0.16) : (isEnabled ? accent.opacity(0.18) : Color.white.opacity(0.08))))
                        .frame(width: 30, height: 30)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(successGreen)
                    } else if isBusy {
                        ProgressView()
                            .scaleEffect(0.75)
                    } else {
                        Text(number)
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundColor(isFailed ? .red : (isEnabled ? accent : Color.white.opacity(0.75)))
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(isDone ? successGreen.opacity(0.9) : Color.white.opacity(0.55))
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                if !isDone {
                    Button {
                        haptic(.medium)
                        action()
                    } label: {
                        Text(buttonTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(isEnabled ? .white : Color.white.opacity(0.35))
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .liquidGlass(in: Capsule(), tint: isEnabled ? accent : nil)
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(!isEnabled)
                }
            }

            if let errorText, !errorText.isEmpty {
                Text(errorText)
                    .font(.caption2)
                    .foregroundColor(.red.opacity(0.92))
                    .padding(.leading, 42)
            }

            extraContent()
                .padding(.leading, 42)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .opacity(isActiveOrDone ? 1.0 : 0.62)
    }

    // MARK: - Marketplaces Section

    private var marketplacesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("المتاجر المدعومة", "Marketplaces"))
                .font(.footnote.weight(.semibold))
                .foregroundColor(Color.white.opacity(0.55))
                .textCase(.uppercase)
                .padding(.horizontal, 4)

            let entries: [(name: String, subtitle: String?, icon: String, tint: Color, badge: String?, url: String, secTitle: String?, secAction: (() -> Void)?)] = [
                ("AltStore PAL", "Delta • UTM SE • Stremio • Fortnite", "arrow.down.app.fill", Color(red: 0.16, green: 0.68, blue: 0.64), nil, "https://altstore.io/download", t("المصادر", "Sources"), { showAltStoreSources = true }),
                ("Epic Games", t("يتطلب تشغيل VPN على دولة أوروبية (مثل السويد) أثناء التثبيت", "Requires an EU VPN (e.g. Sweden) while installing"), "gamecontroller.fill", Color(red: 0.37, green: 0.43, blue: 0.98), "VPN", "https://store.epicgames.com/mobile/ios", nil, nil),
                ("Aptoide iOS", t("ألعاب وتطبيقات + إصدارات قديمة", "Games, apps & older versions"), "square.grid.2x2.fill", Color(red: 0.98, green: 0.48, blue: 0.16), nil, "https://en.aptoide.com/ios/", nil, nil),
                ("Onside", t("تطبيقات وألعاب حصرية للآيفون", "Exclusive iPhone apps & games"), "bag.fill", accent, nil, "https://onside.io", nil, nil),
                ("Skich Store", t("يتطلب تشغيل VPN على دولة أوروبية (مثل السويد) أثناء التثبيت", "Requires an EU VPN (e.g. Sweden) while installing"), "sparkles", Color(red: 0.68, green: 0.36, blue: 0.96), "VPN", "https://skich.app/store", nil, nil),
                ("App Arena!", t("يتطلب تشغيل VPN على اليابان أثناء التثبيت", "Requires a Japan VPN while installing"), "flame.fill", Color(red: 0.95, green: 0.32, blue: 0.38), "VPN", "https://www.app-arena.jp/", nil, nil),
                ("DMM GAMES STORE", t("يتطلب تشغيل VPN على اليابان أثناء التثبيت", "Requires a Japan VPN while installing"), "dice.fill", Color(red: 0.22, green: 0.72, blue: 0.45), "VPN", "https://games.dmm.com/store/download", nil, nil)
            ]
            let sortedEntries = entries.enumerated().sorted { a, b in
                let ap = pinnedStores.contains(a.element.name)
                let bp = pinnedStores.contains(b.element.name)
                if ap != bp { return ap }
                return a.offset < b.offset
            }.map(\.element)

            VStack(spacing: 0) {
                ForEach(Array(sortedEntries.enumerated()), id: \.element.name) { idx, item in
                    if idx > 0 {
                        marketDivider
                    }
                    marketplaceRow(
                        name: item.name,
                        subtitle: item.subtitle,
                        icon: item.icon,
                        tint: item.tint,
                        badge: item.badge,
                        url: item.url,
                        secondaryTitle: item.secTitle,
                        secondaryAction: item.secAction
                    )
                }
            }
            .background(surfaceColor)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(separatorColor, lineWidth: 0.75)
            )

            Text(t(
                "إذا ظهرت رسالة خطأ في نافذة Allow، ارجع هنا واضغط خطوة 4 مرة أخرى ثم أعد التحميل (↻).",
                "If the Allow sheet shows an error, return here, tap Step 4 again, then reload (↻) on the sheet."
            ))
            .font(.caption)
            .foregroundColor(Color.white.opacity(0.45))
            .padding(.horizontal, 4)
        }
    }

    private var marketDivider: some View {
        Rectangle()
            .fill(separatorColor)
            .frame(height: 0.5)
            .padding(.leading, 56)
    }

    @ViewBuilder
    private func marketplaceRow(
        name: String,
        subtitle: String? = nil,
        icon: String,
        tint: Color,
        badge: String? = nil,
        url: String,
        secondaryTitle: String? = nil,
        secondaryAction: (() -> Void)? = nil
    ) -> some View {
        let isPinned = pinnedStores.contains(name)
        let rowHeader = HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.opacity(0.18))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.body)
                        .foregroundColor(.white)

                    if isPinned {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2)
                            .foregroundColor(successGreen)
                    }

                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundColor(Color(red: 0.35, green: 0.78, blue: 1.0))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.18))
                            .clipShape(Capsule())
                    }
                }

                if let subtitle {
                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(badge == "VPN" ? Color(red: 0.45, green: 0.82, blue: 1.0) : Color.white.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        let openPill = Text(t("فتح", "Open"))
            .font(.subheadline.weight(.semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .liquidGlass(in: Capsule(), tint: accent)

        Group {
            if let secondaryTitle, let secondaryAction {
                HStack(spacing: 8) {
                    Link(destination: URL(string: url)!) {
                        rowHeader
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileButtonStyle())

                    Spacer(minLength: 6)

                    Button {
                        haptic(.light)
                        secondaryAction()
                    } label: {
                        Text(secondaryTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .liquidGlass(in: Capsule(), tint: tint)
                    }
                    .buttonStyle(TactileButtonStyle())

                    Link(destination: URL(string: url)!) {
                        openPill
                    }
                    .buttonStyle(TactileButtonStyle())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            } else {
                Link(destination: URL(string: url)!) {
                    HStack(spacing: 12) {
                        rowHeader
                        Spacer(minLength: 8)
                        openPill
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButtonStyle())
            }
        }
        .contextMenu {
            Button {
                haptic(.light)
                togglePinnedStore(name)
            } label: {
                Label(
                    isPinned ? t("إزالة علامة التثبيت", "Unmark Installed") : t("تحديد كمثبّت ✓", "Mark Installed ✓"),
                    systemImage: isPinned ? "checkmark.circle.badge.xmark" : "checkmark.circle"
                )
            }

            if let targetURL = URL(string: url) {
                Button {
                    haptic(.light)
                    UIApplication.shared.open(targetURL)
                } label: {
                    Label(t("فتح في Safari", "Open in Safari"), systemImage: "safari")
                }

                if let chromeURL = URL(string: url.replacingOccurrences(of: "https://", with: "googlechromes://")) {
                    Button {
                        haptic(.light)
                        UIApplication.shared.open(chromeURL) { ok in
                            if !ok {
                                UIApplication.shared.open(targetURL)
                            }
                        }
                    } label: {
                        Label(t("فتح في Chrome", "Open in Chrome"), systemImage: "globe")
                    }
                }

                Button {
                    haptic(.light)
                    UIPasteboard.general.string = url
                } label: {
                    Label(t("نسخ الرابط", "Copy Link"), systemImage: "doc.on.doc")
                }
            }
        }
    }

    // MARK: - Creator Footer (Instagram & Website)

    private var creatorFooter: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Link(destination: URL(string: "https://instagram.com/ippyz")!) {
                    HStack(spacing: 6) {
                        Image(systemName: "at")
                            .font(.caption.weight(.semibold))
                        Text("ippyz")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .liquidGlass(in: Capsule())
                }
                .buttonStyle(TactileButtonStyle())

                Link(destination: URL(string: "https://ippyz.com")!) {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.caption.weight(.semibold))
                        Text("ippyz.com")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .liquidGlass(in: Capsule())
                }
                .buttonStyle(TactileButtonStyle())
            }

            Text("UnlockStore 1.0")
                .font(.caption2)
                .foregroundColor(Color.white.opacity(0.3))
        }
        .padding(.top, 4)
    }

    // MARK: - Logic Helpers

    private func fetchSignedProfile(completion: ((Bool) -> Void)? = nil) {
        guard !fetchingProfile else {
            completion?(mgr.profileReady)
            return
        }
        fetchingProfile = true
        profileError = nil
        RemoteProfileUpdater.shared.refreshProfile { ok, status in
            DispatchQueue.main.async {
                offsets_init()
                mgr.profileReady = lara_profile_ready()
                fetchingProfile = false
                if !mgr.profileReady {
                    profileError = t("تأكد من الاتصال بالإنترنت ثم أعد المحاولة", "Check your internet connection and retry")
                    notifyHaptic(.error)
                } else {
                    profileError = nil
                }
                print("[profileui] fetch result=\(ok ? 1 : 0) status=\(status) ready=\(mgr.profileReady ? 1 : 0)")
                fflush(stdout)
                completion?(mgr.profileReady)
            }
        }
    }

    private func refreshStateAsync() async {
        offsets_init()
        mgr.profileReady = lara_profile_ready()
        if !mgr.profileReady {
            await withCheckedContinuation { continuation in
                fetchSignedProfile { _ in
                    continuation.resume()
                }
            }
        }
    }

    private func checkSilentUpdate() {
        guard let url = URL(string: "https://api.github.com/repos/IPPYZ/unlockstore/releases/latest") else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = obj["tag_name"] as? String,
                  let html = obj["html_url"] as? String,
                  let releaseURL = URL(string: html) else { return }
            let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
            let normalizedTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            if normalizedTag != current {
                DispatchQueue.main.async {
                    availableUpdateTag = tag
                    availableUpdateURL = releaseURL
                }
            }
        }.resume()
    }

    private func resetStepUIState() {
        autoRunning = false
        meRunning = false
        meStatus = ""
        regionFailed = false
        meError = nil
        profileError = nil
        mgr.rcfailed = false
        offsets_init()
        mgr.profileReady = lara_profile_ready()
        notifyHaptic(.success)
    }

    private func startAutoRun() {
        guard !autoRunning, !isdebugged(), completedSteps < 4 else { return }
        autoRunning = true
        autoStep1()
    }

    private func autoStep1() {
        guard autoRunning else { return }
        if mgr.dsready {
            autoStep2()
            return
        }
        if !mgr.profileReady {
            fetchSignedProfile { ready in
                guard ready, autoRunning else {
                    autoRunning = false
                    return
                }
                autoStep1RunCore()
            }
        } else {
            autoStep1RunCore()
        }
    }

    private func autoStep1RunCore() {
        guard autoRunning else { return }
        offsets_init()
        mgr.profileReady = lara_profile_ready()
        mgr.run { ok in
            DispatchQueue.main.async {
                guard ok, autoRunning else {
                    if !ok { notifyHaptic(.error) }
                    autoRunning = false
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    autoStep2()
                }
            }
        }
    }

    private func autoStep2() {
        guard autoRunning else { return }
        let broken = (mgr.sbProc?.isBroken == true)
        if mgr.rcready && !broken {
            autoStep3()
            return
        }
        if broken {
            mgr.rcdestroy()
        }
        mgr.rcinit(process: "SpringBoard", migbypass: false) { success in
            DispatchQueue.main.async {
                if success {
                    mgr.logmsg("rc init succeeded!")
                    let pid = mgr.rccall(name: "getpid")
                    mgr.logmsg("remote getpid() returned: \(pid)")
                    guard autoRunning else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        autoStep3()
                    }
                } else {
                    mgr.logmsg("rc init failed")
                    mgr.rcfailed = true
                    notifyHaptic(.error)
                    autoRunning = false
                }
            }
        }
    }

    private func autoStep3() {
        guard autoRunning else { return }
        if mgr.eligibilitystate == true {
            autoStep4()
            return
        }
        runEligibilityStep(attempt: 1) { ok in
            guard ok, autoRunning else {
                if !ok { notifyHaptic(.error) }
                autoRunning = false
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                autoStep4()
            }
        }
    }

    private func autoStep4() {
        guard autoRunning else { return }
        if mgr.eu1progress + mgr.eu2progress >= 2.0 {
            autoRunning = false
            return
        }
        runRegionSpoofSequential { ok in
            if !ok { notifyHaptic(.error) }
            autoRunning = false
        }
    }

    private func wakeAndInitDaemon(serviceName: String,
                                   process: String,
                                   noSynthetic: Bool = false,
                                   completion: @escaping (RemoteCall?) -> Void) {
        guard let sbProc = mgr.sbProc, !sbProc.isBroken, sbProc.isTargetAlive else {
            completion(nil)
            return
        }
        let isRunning = process.withCString { proc_find_by_name($0) != 0 }
        let startInit = {
            guard let sb = mgr.sbProc, !sb.isBroken, sb.isTargetAlive else {
                completion(nil)
                return
            }
            if noSynthetic {
                rc_set_next_init_no_synthetic(1)
            }
            mgr.rcinitDaemon(serviceName: serviceName,
                             process: process,
                             migbypass: false,
                             completion: completion)
        }
        if isRunning {
            startInit()
        } else {
            DispatchQueue.global(qos: .userInitiated).async {
                wake_up_daemon(sbProc, serviceName, nil)
                usleep(450_000)
                DispatchQueue.main.async {
                    startInit()
                }
            }
        }
    }

    private func canRetry() -> Bool {
        guard let sb = mgr.sbProc else { return false }
        return !sb.isBroken && sb.isTargetAlive
    }

    private func runEligibilityStep(attempt: Int, onDone: ((Bool) -> Void)? = nil) {
        meRunning = true
        meError = nil
        meStatus = attempt > 1 ? "amsaccountsd (\(attempt)/\(maxAttempts))" : "amsaccountsd"

        wakeAndInitDaemon(serviceName: "com.apple.xpc.amsaccountsd",
                          process: "amsaccountsd",
                          noSynthetic: attempt > 1) { proc in
            guard let proc else {
                mgr.logmsg("[MarketplaceEnabler] amsaccountsd RemoteCall init failed (attempt \(attempt)/\(maxAttempts))")
                if attempt < maxAttempts && canRetry() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        runEligibilityStep(attempt: attempt + 1, onDone: onDone)
                    }
                } else {
                    DispatchQueue.main.async {
                        mgr.eligibilitystate = false
                        meError = t("تعذر الاتصال بخدمة الأهلية — تأكد من الخطوة 2 ثم أعد المحاولة", "Could not connect to eligibility service — check Step 2 and retry")
                        meRunning = false
                        meStatus = ""
                        onDone?(false)
                    }
                }
                return
            }

            let ret = me_force_marketplace_eligibility(proc)
            let ok = (ret == 0)
            mgr.logmsg("[MarketplaceEnabler] me_force_marketplace_eligibility() -> \(ret)")
            proc.destroy()

            DispatchQueue.main.async {
                mgr.eligibilitystate = ok
                if !ok {
                    meError = t("فشل تفعيل الأهلية (رمز \(ret))", "Eligibility failed (code \(ret))")
                }
                meRunning = false
                meStatus = ""
                onDone?(ok)
            }
        }
    }

    private func runRegionSpoofSequential(onDone: ((Bool) -> Void)? = nil) {
        meRunning = true
        regionFailed = false
        meError = nil
        if mgr.eu1progress >= 1.0 {
            mgr.eu2progress = 0.0
            runAppStoreComponentsStep(attempt: 1, onDone: onDone)
        } else {
            mgr.eu1progress = 0.0
            mgr.eu2progress = 0.0
            runManagedAppDistributionStep(attempt: 1, onDone: onDone)
        }
    }

    private func runManagedAppDistributionStep(attempt: Int, onDone: ((Bool) -> Void)? = nil) {
        meStatus = attempt > 1
            ? "managedappdistributiond (\(attempt)/\(maxAttempts))"
            : "managedappdistributiond"

        wakeAndInitDaemon(serviceName: "com.apple.managedappdistributiond.xpc",
                          process: "managedappdistributiond",
                          noSynthetic: true) { proc1 in
            guard let proc1 else {
                mgr.logmsg("[MarketplaceEnabler] managedappdistributiond RemoteCall init failed (attempt \(attempt)/\(maxAttempts))")
                if attempt < maxAttempts && canRetry() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        runManagedAppDistributionStep(attempt: attempt + 1, onDone: onDone)
                    }
                } else {
                    DispatchQueue.main.async {
                        regionFailed = true
                        meError = t("تعذر الاتصال بخدمة التوزيع — أعد المحاولة", "Could not connect to distribution service — tap Retry")
                        meRunning = false
                        meStatus = ""
                        onDone?(false)
                    }
                }
                return
            }

            let ok1 = me_override_marketplace_country_code(proc1) { progress in
                DispatchQueue.main.async {
                    mgr.eu1progress = progress
                }
            }
            mgr.logmsg("[MarketplaceEnabler] managedappdistributiond override -> \(ok1 ? "OK" : "FAIL")")
            proc1.destroy()

            if !ok1 {
                DispatchQueue.main.async {
                    regionFailed = true
                    meError = t("فشل تعديل خدمة التوزيع — أعد المحاولة", "Distribution override failed — tap Retry")
                    meRunning = false
                    meStatus = ""
                    onDone?(false)
                }
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                runAppStoreComponentsStep(attempt: 1, onDone: onDone)
            }
        }
    }

    private func runAppStoreComponentsStep(attempt: Int, onDone: ((Bool) -> Void)? = nil) {
        meStatus = attempt > 1
            ? "appstorecomponentsd (\(attempt)/\(maxAttempts))"
            : "appstorecomponentsd"

        wakeAndInitDaemon(serviceName: "com.apple.appstorecomponentsd.xpc",
                          process: "appstorecomponentsd",
                          noSynthetic: true) { proc2 in
            guard let proc2 else {
                mgr.logmsg("[MarketplaceEnabler] appstorecomponentsd RemoteCall init failed (attempt \(attempt)/\(maxAttempts))")
                if attempt < maxAttempts && canRetry() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        runAppStoreComponentsStep(attempt: attempt + 1, onDone: onDone)
                    }
                } else {
                    DispatchQueue.main.async {
                        regionFailed = true
                        meError = t("افتح المتجر من Safari ثم أعد المحاولة", "Open a store in Safari first, then tap Enable")
                        meRunning = false
                        meStatus = ""
                        onDone?(false)
                    }
                }
                return
            }

            let ok2 = me_override_marketplace_country_code(proc2) { progress in
                DispatchQueue.main.async {
                    mgr.eu2progress = progress
                }
            }
            mgr.logmsg("[MarketplaceEnabler] appstorecomponentsd override -> \(ok2 ? "OK" : "FAIL")")
            proc2.destroy()

            DispatchQueue.main.async {
                if !ok2 {
                    regionFailed = true
                    meError = t("فشل تعديل بطاقة المتجر — أعد المحاولة", "Store card override failed — tap Retry")
                }
                meRunning = false
                meStatus = ""
                onDone?(ok2)
            }
        }
    }
}

private struct TactileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.78 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private extension View {
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint).interactive(), in: shape)
            } else {
                self.glassEffect(.regular.interactive(), in: shape)
            }
        } else {
            self
                .background {
                    if let tint {
                        shape.fill(tint.opacity(0.85))
                    } else {
                        shape.fill(.ultraThinMaterial)
                    }
                }
                .overlay(
                    shape.stroke(Color.white.opacity(tint != nil ? 0.28 : 0.16), lineWidth: 0.8)
                )
        }
    }
}

private struct AboutCredit: Identifiable {
    let id = UUID()
    let name: String
    let handle: String
    let roleAr: String
    let roleEn: String
    let url: String
    let avatarURL: String
}

private struct AboutSheetView: View {
    let isAr: Bool
    let lang: String
    let surfaceColor: Color
    let separatorColor: Color
    let accent: Color
    let successGreen: Color
    let logsText: String
    let onResetSteps: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("unlockstore_accent") private var accentTheme: String = "blue"
    @State private var copiedLogs: Bool = false
    @State private var resetDone: Bool = false
    @State private var checkingUpdate: Bool = false
    @State private var updateStatus: String? = nil
    @State private var updateURL: URL? = nil

    private func t(_ ar: String, _ en: String) -> String {
        if lang == "ar" { return ar }
        if lang == "en" { return en }
        return L10n.translate(en: en, lang: lang)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    private var deviceModel: String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return machine
    }

    private var iosVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "iOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    private let credits: [AboutCredit] = [
        AboutCredit(
            name: "Terminus",
            handle: "Revealer-team/Terminus",
            roleAr: "ثغرة النواة والـ ANE R/W",
            roleEn: "Kernel R/W & RemoteCall engine",
            url: "https://github.com/Revealer-team/Terminus",
            avatarURL: "https://avatars.githubusercontent.com/Revealer-team"
        ),
        AboutCredit(
            name: "lara-f2",
            handle: "Ping-2o/lara-f2",
            roleAr: "بنية التشغيل والـ Profiles",
            roleEn: "Runtime & signed offset profiles",
            url: "https://github.com/Ping-2o/lara-f2",
            avatarURL: "https://avatars.githubusercontent.com/Ping-2o"
        ),
        AboutCredit(
            name: "lara",
            handle: "rooootdev/lara",
            roleAr: "الواجهة الأساسية والأدوات",
            roleEn: "Original app foundation",
            url: "https://github.com/rooootdev/lara",
            avatarURL: "https://avatars.githubusercontent.com/rooootdev"
        ),
        AboutCredit(
            name: "MarketplaceEnabler",
            handle: "ichitaso/MarketplaceEnabler",
            roleAr: "تويك تفعيل المتاجر البديلة",
            roleEn: "Alternative marketplace tweak",
            url: "https://github.com/ichitaso/MarketplaceEnabler",
            avatarURL: "https://avatars.githubusercontent.com/ichitaso"
        )
    ]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text(t("حول التطبيق", "About"))
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 32, height: 32)
                                .liquidGlass(in: Circle())
                        }
                        .buttonStyle(TactileButtonStyle())
                    }

                    // Developer Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("المطور", "Developer"))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color.white.opacity(0.55))
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        Link(destination: URL(string: "https://github.com/IPPYZ")!) {
                            HStack(spacing: 14) {
                                avatarView(urlString: "https://avatars.githubusercontent.com/IPPYZ", size: 50)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text("IPPYZ")
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Text("github.com/IPPYZ")
                                        .font(.caption)
                                        .foregroundColor(accent)
                                }

                                Spacer()

                                Image(systemName: isAr ? "chevron.left" : "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(Color.white.opacity(0.35))
                            }
                            .padding(14)
                            .background(surfaceColor)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(separatorColor, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(TactileButtonStyle())
                    }

                    // Tools & Updates Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("الأدوات والتحديثات", "Tools & Updates"))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color.white.opacity(0.55))
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            // Device Info
                            HStack {
                                Label(t("الجهاز", "Device"), systemImage: "iphone")
                                    .font(.subheadline)
                                    .foregroundColor(.white)
                                Spacer()
                                Text("\(deviceModel) · \(iosVersion)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundColor(Color.white.opacity(0.55))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)

                            sheetDivider

                            // Update Check
                            Button {
                                checkForUpdates()
                            } label: {
                                HStack {
                                    Label(t("التحقق من التحديثات", "Check for Updates"), systemImage: "arrow.triangle.2.circlepath")
                                        .font(.subheadline)
                                        .foregroundColor(.white)
                                    Spacer()
                                    if checkingUpdate {
                                        ProgressView().scaleEffect(0.75)
                                    } else if let updateStatus {
                                        Text(updateStatus)
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(updateURL != nil ? accent : successGreen)
                                    } else {
                                        Text("v\(appVersion)")
                                            .font(.caption)
                                            .foregroundColor(Color.white.opacity(0.45))
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButtonStyle())
                            .disabled(checkingUpdate)

                            if let updateURL {
                                sheetDivider
                                Link(destination: updateURL) {
                                    HStack {
                                        Label(t("تحميل التحديث من Releases", "Download Update"), systemImage: "arrow.down.circle.fill")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundColor(accent)
                                        Spacer()
                                        Image(systemName: isAr ? "chevron.left" : "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(accent.opacity(0.6))
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(TactileButtonStyle())
                            }

                            sheetDivider

                            // Copy Logs
                            Button {
                                let text = logsText.isEmpty ? "[UnlockStore] No logs recorded yet." : logsText
                                UIPasteboard.general.string = text
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                copiedLogs = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    copiedLogs = false
                                }
                            } label: {
                                HStack {
                                    Label(t("نسخ السجلات", "Copy Logs"), systemImage: "doc.on.doc")
                                        .font(.subheadline)
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text(copiedLogs ? t("تم النسخ ✓", "Copied ✓") : t("للدعم الفني", "Support"))
                                        .font(.caption)
                                        .foregroundColor(copiedLogs ? successGreen : Color.white.opacity(0.45))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButtonStyle())

                            sheetDivider

                            // Share App
                            ShareLink(item: URL(string: "https://ippyz.com")!) {
                                HStack {
                                    Label(t("مشاركة التطبيق", "Share UnlockStore"), systemImage: "square.and.arrow.up")
                                        .font(.subheadline)
                                        .foregroundColor(.white)
                                    Spacer()
                                    Text("ippyz.com")
                                        .font(.caption)
                                        .foregroundColor(Color.white.opacity(0.45))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButtonStyle())

                            sheetDivider

                            // Reset Step UI State
                            Button {
                                onResetSteps()
                                resetDone = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    resetDone = false
                                }
                            } label: {
                                HStack {
                                    Label(t("إعادة ضبط حالة الواجهة", "Reset UI State"), systemImage: "arrow.counterclockwise")
                                        .font(.subheadline)
                                        .foregroundColor(.orange)
                                    Spacer()
                                    if resetDone {
                                        Text(t("تم ✓", "Done ✓"))
                                            .font(.caption)
                                            .foregroundColor(successGreen)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButtonStyle())

                            sheetDivider

                            Button {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                UserDefaults.standard.removeObject(forKey: "unlockstore_accent")
                                UserDefaults.standard.removeObject(forKey: "unlockstore_notes_expanded")
                                UserDefaults.standard.removeObject(forKey: "unlockstore_pinned_stores")
                                UserDefaults.standard.removeObject(forKey: "unlockstore_pinned_sources")
                                accentTheme = "blue"
                                resetDone = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                                    resetDone = false
                                }
                            } label: {
                                HStack {
                                    Label(t("إعادة تعيين التفضيلات", "Reset Preferences"), systemImage: "slider.horizontal.3")
                                        .font(.subheadline)
                                        .foregroundColor(Color.white.opacity(0.85))
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TactileButtonStyle())
                        }
                        .background(surfaceColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(separatorColor, lineWidth: 0.75)
                        )
                    }

                    // Theme Accent Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("لون المظهر", "Theme Color"))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color.white.opacity(0.55))
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        HStack(spacing: 12) {
                            ForEach([
                                ("blue", Color(red: 0.04, green: 0.52, blue: 1.0)),
                                ("purple", Color(red: 0.69, green: 0.32, blue: 0.87)),
                                ("green", Color(red: 0.19, green: 0.82, blue: 0.35)),
                                ("orange", Color(red: 1.0, green: 0.58, blue: 0.0)),
                                ("pink", Color(red: 1.0, green: 0.22, blue: 0.48))
                            ], id: \.0) { key, color in
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    accentTheme = key
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(color)
                                            .frame(width: 32, height: 32)
                                        if accentTheme == key {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(.white)
                                        }
                                    }
                                    .overlay(
                                        Circle()
                                            .stroke(accentTheme == key ? Color.white : Color.clear, lineWidth: 2)
                                    )
                                }
                                .buttonStyle(TactileButtonStyle())
                            }
                            Spacer()
                        }
                        .padding(14)
                        .background(surfaceColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(separatorColor, lineWidth: 0.75)
                        )
                    }

                    // Quick FAQ Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("حلول سريعة", "Quick FAQ"))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color.white.opacity(0.55))
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t("فشلت الخطوة 4؟", "Step 4 failed?"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                Text(t("شغّل VPN أوروبي أو افتح AltStore PAL واضغط Download الأخضر ثم ارجع واضغط إعادة.", "Turn on an EU VPN or open AltStore PAL, tap green Download, then return and tap Retry."))
                                    .font(.caption2)
                                    .foregroundColor(Color.white.opacity(0.58))
                            }
                            Divider().background(separatorColor)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t("متى أحتاج VPN؟", "When is VPN needed?"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.white)
                                Text(t("Epic Games و Skich تحتاج VPN أوروبي (السويد)؛ و App Arena و DMM تحتاج VPN ياباني.", "Epic Games & Skich need an EU VPN (Sweden); App Arena & DMM need a Japan VPN."))
                                    .font(.caption2)
                                    .foregroundColor(Color.white.opacity(0.58))
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(surfaceColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(separatorColor, lineWidth: 0.75)
                        )
                    }

                    // Open-Source Credits Section
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("المشاريع المعتمدة", "Credits & Sources"))
                            .font(.footnote.weight(.semibold))
                            .foregroundColor(Color.white.opacity(0.55))
                            .textCase(.uppercase)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(credits.enumerated()), id: \.element.id) { index, item in
                                Link(destination: URL(string: item.url)!) {
                                    HStack(spacing: 12) {
                                        avatarView(urlString: item.avatarURL, size: 38)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.body.weight(.medium))
                                                .foregroundColor(.white)
                                            Text(item.handle)
                                                .font(.caption2)
                                                .foregroundColor(Color.white.opacity(0.55))
                                            Text(t(item.roleAr, item.roleEn))
                                                .font(.caption2)
                                                .foregroundColor(Color.white.opacity(0.4))
                                        }

                                        Spacer()

                                        Image(systemName: isAr ? "chevron.left" : "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(Color.white.opacity(0.3))
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(TactileButtonStyle())

                                if index < credits.count - 1 {
                                    Rectangle()
                                        .fill(separatorColor)
                                        .frame(height: 0.5)
                                        .padding(.leading, 64)
                                }
                            }
                        }
                        .background(surfaceColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(separatorColor, lineWidth: 0.75)
                        )
                    }
                }
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var sheetDivider: some View {
        Rectangle()
            .fill(separatorColor)
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    private func checkForUpdates() {
        guard !checkingUpdate,
              let apiURL = URL(string: "https://api.github.com/repos/IPPYZ/unlockstore/releases/latest") else { return }
        checkingUpdate = true
        updateStatus = nil
        updateURL = nil

        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 10

        URLSession.shared.dataTask(with: req) { data, _, error in
            DispatchQueue.main.async {
                checkingUpdate = false
                guard error == nil, let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    updateStatus = t("تعذر الفحص", "Check failed")
                    return
                }
                let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                if cleanTag.compare(appVersion, options: .numeric) == .orderedDescending,
                   let html = json["html_url"] as? String,
                   let releaseURL = URL(string: html) {
                    updateStatus = t("تحديث متاح: \(tag)", "Update: \(tag)")
                    updateURL = releaseURL
                } else {
                    updateStatus = t("أنت على أحدث إصدار ✓", "Up to date ✓")
                }
            }
        }.resume()
    }

    private func avatarView(urlString: String, size: CGFloat) -> some View {
        AsyncImage(url: URL(string: urlString)) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            default:
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundColor(Color.white.opacity(0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(separatorColor, lineWidth: 0.75))
    }
}

private struct AltStoreSourceItem: Identifiable {
    let id = UUID()
    let name: String
    let descAr: String
    let descEn: String
    let url: String
    let icon: String
    let tint: Color
}

private struct AltStoreSourcesSheetView: View {
    @Environment(\.dismiss) private var dismiss

    let isAr: Bool
    let lang: String
    let surfaceColor: Color
    let separatorColor: Color
    let accent: Color
    let successGreen: Color

    @AppStorage("unlockstore_pinned_sources") private var pinnedSourcesRaw: String = ""
    @State private var copiedURL: String? = nil
    @State private var searchText: String = ""
    @State private var selectedCategory: String = "all"
    @State private var customURL: String = ""
    @State private var showMissingAltStoreAlert: Bool = false
    @State private var checkingSources: Bool = false
    @State private var sourceHealth: [String: Bool] = [:]

    private var pinnedSources: Set<String> {
        Set(pinnedSourcesRaw.split(separator: ",").map(String.init))
    }

    private func togglePinnedSource(_ url: String) {
        var set = pinnedSources
        if set.contains(url) {
            set.remove(url)
        } else {
            set.insert(url)
        }
        pinnedSourcesRaw = set.sorted().joined(separator: ",")
    }

    private func category(for item: AltStoreSourceItem) -> String {
        switch item.name {
        case "Epic Games", "stux Games", "SquadBlast", "StarterSeeds", "Anne Ferret's Apps", "CourtPredict":
            return "games"
        case "UTM SE", "Andarium (Kernarium)":
            return "emulators"
        case "Stremio", "EmptyPipe", "Moga", "Artemis", "Marten", "Loops by Pixelfed", "PeerTube (Framasoft)", "Nickel":
            return "media"
        default:
            return "tools"
        }
    }

    private var filteredSources: [AltStoreSourceItem] {
        let filtered = sources.filter { item in
            let matchesCategory: Bool = {
                switch selectedCategory {
                case "pinned": return pinnedSources.contains(item.url)
                case "all": return true
                default: return category(for: item) == selectedCategory
                }
            }()
            if !matchesCategory { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return item.name.lowercased().contains(q)
                || item.descAr.lowercased().contains(q)
                || item.descEn.lowercased().contains(q)
        }
        return filtered.enumerated().sorted { a, b in
            let ap = pinnedSources.contains(a.element.url)
            let bp = pinnedSources.contains(b.element.url)
            if ap != bp { return ap }
            return a.offset < b.offset
        }.map(\.element)
    }

    private func checkSourcesHealth() {
        guard !checkingSources else { return }
        checkingSources = true
        sourceHealth = [:]
        let allURLs = sources.map(\.url)
        let group = DispatchGroup()
        for raw in allURLs {
            guard let url = URL(string: raw) else { continue }
            group.enter()
            var req = URLRequest(url: url, timeoutInterval: 4)
            req.httpMethod = "HEAD"
            URLSession.shared.dataTask(with: req) { _, resp, err in
                let ok = (err == nil) && ((resp as? HTTPURLResponse)?.statusCode ?? 500) < 400
                DispatchQueue.main.async {
                    sourceHealth[raw] = ok
                }
                group.leave()
            }.resume()
        }
        group.notify(queue: .main) {
            checkingSources = false
        }
    }

    private func openInAltStore(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
        if let deepLink = URL(string: "altstore://source?url=\(encoded)") {
            UIApplication.shared.open(deepLink) { ok in
                if !ok {
                    showMissingAltStoreAlert = true
                }
            }
        }
    }

    private func t(_ ar: String, _ en: String) -> String {
        if lang == "ar" { return ar }
        if lang == "en" { return en }
        return L10n.translate(en: en, lang: lang)
    }

    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private var sources: [AltStoreSourceItem] {[
        AltStoreSourceItem(
            name: "Epic Games",
            descAr: "Fortnite و Fall Guys و Rocket League Sideswipe",
            descEn: "Fortnite, Fall Guys & Rocket League Sideswipe",
            url: "https://content-download-egs.distro.on.epicgames.com/iOS/altstore/source.json",
            icon: "gamecontroller.fill",
            tint: Color(red: 0.37, green: 0.43, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "UTM SE",
            descAr: "تشغيل أنظمة Windows و Linux على الآيفون",
            descEn: "Virtual machine for running Windows & Linux",
            url: "https://pal.getutm.app/config.json",
            icon: "desktopcomputer",
            tint: Color(red: 0.30, green: 0.65, blue: 1.0)
        ),
        AltStoreSourceItem(
            name: "Andarium (Kernarium)",
            descAr: "محاكي أندرويد على iOS",
            descEn: "Android emulator on iOS",
            url: "https://raw.githubusercontent.com/imxieyi/Kernarium/main/sideload/altstore-pal.json",
            icon: "cpu.fill",
            tint: Color(red: 0.24, green: 0.78, blue: 0.48)
        ),
        AltStoreSourceItem(
            name: "Stremio",
            descAr: "مشغل وبث الأفلام والمسلسلات عبر الإضافات",
            descEn: "Media center & video streaming hub",
            url: "https://dl.strem.io/apple/altstore/source.json",
            icon: "play.tv.fill",
            tint: Color(red: 0.56, green: 0.36, blue: 0.96)
        ),
        AltStoreSourceItem(
            name: "iTorrent",
            descAr: "تحميل ملفات التورنت مباشرة على الآيفون",
            descEn: "Native BitTorrent client for iOS",
            url: "https://xitrix.github.io/iTorrent/AltStoreEU.json",
            icon: "arrow.down.circle.fill",
            tint: Color(red: 0.16, green: 0.68, blue: 0.64)
        ),
        AltStoreSourceItem(
            name: "JSTorrent",
            descAr: "عميل تورنت بديل سريع وخفيف",
            descEn: "Lightweight BitTorrent client",
            url: "https://raw.githubusercontent.com/kzahel/JSTorrent/main/website/public/altstore-source.json",
            icon: "arrow.down.doc.fill",
            tint: Color(red: 0.20, green: 0.72, blue: 0.85)
        ),
        AltStoreSourceItem(
            name: "qBitControl",
            descAr: "إدارة سيرفر qBittorrent عن بُعد",
            descEn: "Remote manager for qBittorrent",
            url: "https://raw.githubusercontent.com/Michael-128/qBitControl-releases/main/source.json",
            icon: "server.rack",
            tint: Color(red: 0.40, green: 0.60, blue: 0.95)
        ),
        AltStoreSourceItem(
            name: "qBitConnect",
            descAr: "متابعة وإدارة تحميلات qBittorrent",
            descEn: "Connect & control qBittorrent",
            url: "https://raw.githubusercontent.com/RajnishOne/qbitconnect-releases/main/altstore-pal.json",
            icon: "network",
            tint: Color(red: 0.32, green: 0.54, blue: 0.92)
        ),
        AltStoreSourceItem(
            name: "StikDebug",
            descAr: "أداة تصحيح وتفعيل JIT للتطبيقات",
            descEn: "On-device JIT & debugging utility",
            url: "https://stikdebug.xyz/index.json",
            icon: "wrench.and.screwdriver.fill",
            tint: Color(red: 0.95, green: 0.55, blue: 0.18)
        ),
        AltStoreSourceItem(
            name: "Cizzuk Source",
            descAr: "Deflector و أدوات تخصيص البحث في Safari",
            descEn: "Deflector & Safari search utilities",
            url: "https://i.cizzuk.net/altstore/source.pal.json",
            icon: "safari.fill",
            tint: Color(red: 0.25, green: 0.70, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "SquadBlast",
            descAr: "لعبة أكشن وتصويب جماعية أونلاين",
            descEn: "Multiplayer action shooter game",
            url: "https://cdn.squadblast.com/market/marketplace.json",
            icon: "scope",
            tint: Color(red: 0.96, green: 0.36, blue: 0.24)
        ),
        AltStoreSourceItem(
            name: "Loops by Pixelfed",
            descAr: "منصة فيديوهات قصيرة مفتوحة المصدر",
            descEn: "Open-source short video platform",
            url: "https://loopsusercontent.com/apps/ios/alt/repo-source.json",
            icon: "video.fill",
            tint: Color(red: 0.85, green: 0.35, blue: 0.78)
        ),
        AltStoreSourceItem(
            name: "PeerTube (Framasoft)",
            descAr: "مشاهدة فيديوهات PeerTube اللامركزية",
            descEn: "Decentralized video streaming app",
            url: "https://altstore.framasoft.org/source.json",
            icon: "play.rectangle.fill",
            tint: Color(red: 0.95, green: 0.45, blue: 0.20)
        ),
        AltStoreSourceItem(
            name: "Nickel",
            descAr: "تطبيق مفتوح المصدر لتحميل الميديا (Palladium و Nickel)",
            descEn: "Media downloader apps (Palladium & Nickel)",
            url: "https://altstore.getnickel.site/",
            icon: "sparkles",
            tint: Color(red: 0.65, green: 0.45, blue: 0.96)
        ),
        AltStoreSourceItem(
            name: "EmptyPipe",
            descAr: "تحميل الفيديوهات من Piped / يوتيوب",
            descEn: "Download videos from Piped instances",
            url: "https://raw.githubusercontent.com/cbruegg/altstore-source/refs/heads/main/source.json",
            icon: "arrow.down.to.line.circle.fill",
            tint: Color(red: 0.95, green: 0.28, blue: 0.30)
        ),
        AltStoreSourceItem(
            name: "Moga",
            descAr: "قارئ مانجا بتصميم أنيق (MangaDex)",
            descEn: "MangaDex reader for iOS",
            url: "https://raw.githubusercontent.com/inb4ohnoes/moga-releases/refs/heads/master/moga-pal-source.json",
            icon: "book.fill",
            tint: Color(red: 0.98, green: 0.52, blue: 0.22)
        ),
        AltStoreSourceItem(
            name: "Artemis",
            descAr: "عميل بديل لمشاهدة الأنمي (HIDIVE)",
            descEn: "Alternative client for HIDIVE",
            url: "https://raw.githubusercontent.com/Auties00/Artemis/refs/heads/main/source_pal.json",
            icon: "tv.fill",
            tint: Color(red: 0.22, green: 0.70, blue: 0.96)
        ),
        AltStoreSourceItem(
            name: "stux Games",
            descAr: "7 ألعاب مستقلة (Pocket FPS Zombies و Flap That Cat)",
            descEn: "7 indie games including Pocket FPS Zombies",
            url: "https://alt.stux.me/repo.json",
            icon: "gamecontroller.fill",
            tint: Color(red: 0.58, green: 0.42, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "HackerWeb",
            descAr: "قارئ أخبار التقنية Hacker News",
            descEn: "Read-only Hacker News client",
            url: "https://alt.hackerwebapp.com/PALSource.json",
            icon: "newspaper.fill",
            tint: Color(red: 0.98, green: 0.44, blue: 0.14)
        ),
        AltStoreSourceItem(
            name: "SalupovTeam",
            descAr: "أدوات Remind و Bacon لفحص البلوتوث",
            descEn: "Remind & Bacon Bluetooth toolkit",
            url: "https://adp.salupovteam.com/altrepo.json",
            icon: "antenna.radiowaves.left.and.right",
            tint: Color(red: 0.18, green: 0.68, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "StarterSeeds",
            descAr: "مشغل ومنظم ألعاب",
            descEn: "Game launcher utility",
            url: "https://atkins.sh/altstore/apps.json",
            icon: "play.circle.fill",
            tint: Color(red: 0.30, green: 0.80, blue: 0.48)
        ),
        AltStoreSourceItem(
            name: "Zoe's Source",
            descAr: "5 أدوات وألعاب خفيفة (SoundLocks و Goose Clicker)",
            descEn: "5 indie utilities & mini-games",
            url: "https://raw.githubusercontent.com/zobeez/zoes-source/refs/heads/main/pal_source.json",
            icon: "wand.and.stars",
            tint: Color(red: 0.92, green: 0.38, blue: 0.68)
        ),
        AltStoreSourceItem(
            name: "iPhanpy",
            descAr: "تطبيق تصفح Mastodon سريع",
            descEn: "Minimalist Mastodon client",
            url: "https://raw.githubusercontent.com/matfantinel/iphanpy/refs/heads/main/altstore/source.json",
            icon: "bubble.left.and.bubble.right.fill",
            tint: Color(red: 0.40, green: 0.45, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "Spark Social",
            descAr: "تطبيق تواصل اجتماعي",
            descEn: "Social timeline app",
            url: "https://distribution.sprk.systems/source.json",
            icon: "bolt.fill",
            tint: Color(red: 0.98, green: 0.68, blue: 0.20)
        ),
        AltStoreSourceItem(
            name: "Holos Social",
            descAr: "تطبيق Fediverse مفتوح المصدر",
            descEn: "Open-source Fediverse client",
            url: "https://files.fedilab.app/altstore/pal.json",
            icon: "globe.europe.africa.fill",
            tint: Color(red: 0.26, green: 0.72, blue: 0.82)
        ),
        AltStoreSourceItem(
            name: "WebSocketClient",
            descAr: "أداة مطورين لاختبار اتصال WebSocket",
            descEn: "Developer WebSocket testing tool",
            url: "https://as.nnsnodnb.moe/source.pal.json",
            icon: "chevron.left.forwardslash.chevron.right",
            tint: Color(red: 0.45, green: 0.78, blue: 0.55)
        ),
        AltStoreSourceItem(
            name: "StationUp",
            descAr: "التحكم بمحطات SteamVR Base Stations",
            descEn: "Control SteamVR Base Stations",
            url: "https://foxxoccino.github.io/PALSource.json",
            icon: "dot.radiowaves.left.and.right",
            tint: Color(red: 0.35, green: 0.62, blue: 0.96)
        ),
        AltStoreSourceItem(
            name: "Atelier (13 Apps)",
            descAr: "13 تطبيق إنتاجية وميديا (Reader و Albums و Tables)",
            descEn: "13 indie productivity & media apps",
            url: "https://atelier.ktgk.app/altstore/source.json",
            icon: "square.grid.3x3.fill",
            tint: Color(red: 0.32, green: 0.72, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "Marten",
            descAr: "مشغل ومكتبة ميديا متكاملة",
            descEn: "Media player and library",
            url: "https://getmarten.app/altstore-pal.json",
            icon: "play.circle.fill",
            tint: Color(red: 0.96, green: 0.42, blue: 0.28)
        ),
        AltStoreSourceItem(
            name: "Finanze",
            descAr: "متابعة المحفظة والأصول المالية بخصوصية",
            descEn: "Private portfolio & asset tracker",
            url: "https://static.finanze.me/store/altstore/source.json",
            icon: "chart.line.uptrend.xyaxis",
            tint: Color(red: 0.19, green: 0.82, blue: 0.35)
        ),
        AltStoreSourceItem(
            name: "Camelus",
            descAr: "تطبيق تواصل Nostr مفتوح المصدر",
            descEn: "Nostr microblogging client",
            url: "https://camelus.app/.well-known/sources/alt-store-source.json",
            icon: "bubble.right.fill",
            tint: Color(red: 0.95, green: 0.58, blue: 0.20)
        ),
        AltStoreSourceItem(
            name: "Quriosities",
            descAr: "Feditext و أدوات البطاقات الذكية",
            descEn: "Feditext & smartcard utilities",
            url: "https://altstore.content.as207960.net/source.json",
            icon: "cpu",
            tint: Color(red: 0.52, green: 0.48, blue: 0.98)
        ),
        AltStoreSourceItem(
            name: "Anne Ferret's Apps",
            descAr: "تطبيقات RelCheck و VGTrivia للألعاب",
            descEn: "RelCheck & VGTrivia gaming trivia",
            url: "https://altstore.anneferret.eu/source.json",
            icon: "questionmark.circle.fill",
            tint: Color(red: 0.88, green: 0.38, blue: 0.65)
        ),
        AltStoreSourceItem(
            name: "CourtPredict",
            descAr: "توقعات ونتائج مباريات كرة السلة",
            descEn: "Basketball game predictor",
            url: "https://courtpredict-ios.web.app/PALSource.json",
            icon: "basketball.fill",
            tint: Color(red: 0.98, green: 0.48, blue: 0.16)
        ),
        AltStoreSourceItem(
            name: "Volksverpetzer",
            descAr: "تطبيق أخبار وتحقق من الحقائق",
            descEn: "News & fact-checking app",
            url: "https://vvpapps.b-cdn.net/source.json",
            icon: "checkmark.seal.fill",
            tint: Color(red: 0.25, green: 0.58, blue: 0.96)
        )
    ]}

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill")
                            .font(.subheadline)
                            .foregroundColor(accent)
                            .padding(.top, 2)
                        Text(t(
                            "ثبّت متجر AltStore PAL أولاً، ثم اضغط «إضافة» على أي مصدر لإضافته مباشرة داخل AltStore PAL (أو انسخ الرابط وأضفه من تبويب Sources).",
                            "Install AltStore PAL first, then tap Add on any source to open it directly in AltStore PAL (or copy its JSON URL)."
                        ))
                        .font(.caption)
                        .foregroundColor(Color.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surfaceColor)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(separatorColor, lineWidth: 0.75)
                    )

                    // Custom Source URL Input
                    HStack(spacing: 8) {
                        Image(systemName: "link")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.5))
                        TextField(t("رابط مصدر مخصص (.json)...", "Custom source URL (.json)..."), text: $customURL)
                            .font(.caption)
                            .foregroundColor(.white)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .keyboardType(.URL)
                        Button {
                            haptic(.medium)
                            openInAltStore(customURL)
                        } label: {
                            Text(t("إضافة", "Add"))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .liquidGlass(in: Capsule(), tint: accent)
                        }
                        .disabled(customURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(surfaceColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(separatorColor, lineWidth: 0.75)
                    )

                    // Search Bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundColor(Color.white.opacity(0.45))
                        TextField(t("ابحث في المصادر...", "Search sources..."), text: $searchText)
                            .font(.subheadline)
                            .foregroundColor(.white)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(Color.white.opacity(0.45))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(surfaceColor)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(separatorColor, lineWidth: 0.75)
                    )

                    // Category Filter Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach([
                                ("all", t("الكل", "All")),
                                ("games", t("ألعاب", "Games")),
                                ("emulators", t("محاكيات", "Emulators")),
                                ("media", t("ميديا", "Media")),
                                ("tools", t("أدوات", "Tools")),
                                ("pinned", t("المثبتة ★", "Pinned ★"))
                            ], id: \.0) { key, title in
                                Button {
                                    haptic(.light)
                                    selectedCategory = key
                                } label: {
                                    Text(title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(selectedCategory == key ? .white : Color.white.opacity(0.65))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .liquidGlass(in: Capsule(), tint: selectedCategory == key ? accent : nil)
                                }
                                .buttonStyle(TactileButtonStyle())
                            }
                        }
                    }

                    Link(destination: URL(string: "https://explore.alt.store/directory")!) {
                        HStack(spacing: 10) {
                            Image(systemName: "globe")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Text(t("تصفح دليل AltStore PAL الرسمي (76+ مصدر)", "Browse Official AltStore PAL Directory (76+ Sources)"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.white)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color.white.opacity(0.85))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .liquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tint: Color(red: 0.16, green: 0.68, blue: 0.64))
                    }
                    .buttonStyle(TactileButtonStyle())

                    let items = filteredSources
                    if items.isEmpty {
                        Text(t("لا توجد مصادر مطابقة", "No matching sources"))
                            .font(.subheadline)
                            .foregroundColor(Color.white.opacity(0.5))
                            .padding(.vertical, 28)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    Rectangle()
                                        .fill(separatorColor)
                                        .frame(height: 0.5)
                                        .padding(.leading, 56)
                                }
                                sourceRow(item)
                            }
                        }
                        .background(surfaceColor)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(separatorColor, lineWidth: 0.75)
                        )
                    }
                }
                .frame(maxWidth: 580)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(t("مصادر AltStore PAL", "AltStore PAL Sources"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        haptic(.light)
                        checkSourcesHealth()
                    } label: {
                        if checkingSources {
                            ProgressView()
                                .scaleEffect(0.75)
                        } else {
                            Text(t("فحص", "Check"))
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .disabled(checkingSources)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(t("إغلاق", "Done")) {
                        haptic(.light)
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
            .alert(t("AltStore PAL غير مثبت", "AltStore PAL Not Installed"), isPresented: $showMissingAltStoreAlert) {
                Button(t("تحميل AltStore PAL", "Download AltStore PAL")) {
                    if let dl = URL(string: "https://altstore.io/download") {
                        UIApplication.shared.open(dl)
                    }
                }
                Button(t("إغلاق", "Done"), role: .cancel) {}
            } message: {
                Text(t(
                    "يبدو أن تطبيق AltStore PAL غير مثبت على جهازك. قم بتثبيته أولاً ثم أضف المصادر.",
                    "AltStore PAL does not appear to be installed on your device. Install it first, then add sources."
                ))
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sourceRow(_ item: AltStoreSourceItem) -> some View {
        let isPinned = pinnedSources.contains(item.url)
        let health = sourceHealth[item.url]
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(item.tint.opacity(0.18))
                    .frame(width: 30, height: 30)
                Image(systemName: item.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(item.tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .foregroundColor(.white)
                    if isPinned {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundColor(.yellow)
                    }
                    if let health {
                        Circle()
                            .fill(health ? successGreen : Color.orange)
                            .frame(width: 6, height: 6)
                    }
                }
                Text(t(item.descAr, item.descEn))
                    .font(.caption2)
                    .foregroundColor(Color.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            Button {
                haptic(.light)
                UIPasteboard.general.string = item.url
                copiedURL = item.url
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                    if copiedURL == item.url {
                        copiedURL = nil
                    }
                }
            } label: {
                Image(systemName: copiedURL == item.url ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(copiedURL == item.url ? successGreen : Color.white.opacity(0.75))
                    .frame(width: 32, height: 32)
                    .liquidGlass(in: Circle(), tint: nil)
            }
            .buttonStyle(TactileButtonStyle())

            Button {
                haptic(.medium)
                openInAltStore(item.url)
            } label: {
                Text(t("إضافة", "Add"))
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .liquidGlass(in: Capsule(), tint: accent)
            }
            .buttonStyle(TactileButtonStyle())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contextMenu {
            Button {
                haptic(.medium)
                openInAltStore(item.url)
            } label: {
                Label(t("إضافة في AltStore PAL", "Add in AltStore PAL"), systemImage: "plus.app")
            }

            Button {
                haptic(.light)
                UIPasteboard.general.string = item.url
                copiedURL = item.url
            } label: {
                Label(t("نسخ الرابط", "Copy Link"), systemImage: "doc.on.doc")
            }

            if let shareURL = URL(string: item.url) {
                ShareLink(item: shareURL) {
                    Label(t("مشاركة الرابط", "Share Link"), systemImage: "square.and.arrow.up")
                }
            }

            Button {
                haptic(.light)
                togglePinnedSource(item.url)
            } label: {
                Label(
                    isPinned ? t("إزالة من المثبتة", "Unpin") : t("تثبيت في المفضلة ★", "Pin to Favorites ★"),
                    systemImage: isPinned ? "star.slash" : "star.fill"
                )
            }
        }
    }
}

private enum UnlockStoreLanguage: String, CaseIterable, Identifiable {
    case ar
    case en
    case zh
    case zhHant = "zh-Hant"
    case id
    case ru
    case tr
    case ko
    case vi
    case th
    case hi
    case uk
    case ms
    case es
    case fr
    case pt
    case ja
    case de

    var id: String { rawValue }

    var shortCode: String {
        switch self {
        case .ar: return "AR"
        case .en: return "EN"
        case .zh: return "简中"
        case .zhHant: return "繁中"
        case .id: return "ID"
        case .ru: return "RU"
        case .tr: return "TR"
        case .ko: return "한국어"
        case .vi: return "VI"
        case .th: return "ไทย"
        case .hi: return "HI"
        case .uk: return "UK"
        case .ms: return "MS"
        case .es: return "ES"
        case .fr: return "FR"
        case .pt: return "PT"
        case .ja: return "日本語"
        case .de: return "DE"
        }
    }

    var displayName: String {
        switch self {
        case .ar: return "العربية"
        case .en: return "English"
        case .zh: return "中文 (简体)"
        case .zhHant: return "中文 (繁體)"
        case .id: return "Bahasa Indonesia"
        case .ru: return "Русский"
        case .tr: return "Türkçe"
        case .ko: return "한국어"
        case .vi: return "Tiếng Việt"
        case .th: return "ภาษาไทย"
        case .hi: return "हिन्दी"
        case .uk: return "Українська"
        case .ms: return "Bahasa Melayu"
        case .es: return "Español"
        case .fr: return "Français"
        case .pt: return "Português"
        case .ja: return "日本語"
        case .de: return "Deutsch"
        }
    }
}

private enum L10n {
    static func translate(en: String, lang: String) -> String {
        if en.hasPrefix("Eligibility failed (code "), en.hasSuffix(")") {
            let code = String(en.dropFirst("Eligibility failed (code ".count).dropLast())
            switch lang {
            case "zh": return "资格激活失败 (代码 \(code))"
            case "zh-Hant": return "資格啟用失敗 (代碼 \(code))"
            case "id": return "Gagal mengaktifkan kelayakan (kode \(code))"
            case "ru": return "Ошибка активации (код \(code))"
            case "tr": return "Uygunluk etkinleştirilemedi (kod \(code))"
            case "ko": return "자격 활성화 실패 (코드 \(code))"
            case "vi": return "Kích hoạt thất bại (mã \(code))"
            case "th": return "เปิดใช้งานสิทธิ์ไม่สำเร็จ (รหัส \(code))"
            case "hi": return "पात्रता विफल (कोड \(code))"
            case "uk": return "Помилка активації (код \(code))"
            case "ms": return "Kelayakan gagal (kod \(code))"
            case "es": return "Error de elegibilidad (código \(code))"
            case "fr": return "Échec d'éligibilité (code \(code))"
            case "pt": return "Falha na elegibilidade (código \(code))"
            case "ja": return "利用資格の有効化に失敗 (コード \(code))"
            case "de": return "Berechtigung fehlgeschlagen (Code \(code))"
            default: return en
            }
        }
        if en.hasPrefix("Update: ") {
            let tag = String(en.dropFirst("Update: ".count))
            switch lang {
            case "zh": return "有可用更新: \(tag)"
            case "zh-Hant": return "有可用更新: \(tag)"
            case "id": return "Pembaruan tersedia: \(tag)"
            case "ru": return "Доступно обновление: \(tag)"
            case "tr": return "Güncelleme: \(tag)"
            case "ko": return "업데이트: \(tag)"
            case "vi": return "Cập nhật mới: \(tag)"
            case "th": return "มีอัปเดต: \(tag)"
            case "hi": return "अपडेट: \(tag)"
            case "uk": return "Оновлення: \(tag)"
            case "ms": return "Kemas kini: \(tag)"
            case "es": return "Actualización: \(tag)"
            case "fr": return "Mise à jour : \(tag)"
            case "pt": return "Atualização: \(tag)"
            case "ja": return "アップデート: \(tag)"
            case "de": return "Update: \(tag)"
            default: return en
            }
        }
        return table[en]?[lang] ?? en
    }

    private static let table: [String: [String: String]] = [
        "Alternative Marketplace Enabler": [
            "zh": "iPhone 第三方应用商店激活工具", "zh-Hant": "iPhone 第三方應用程式商店啟用工具",
            "id": "Pengaktif Toko Aplikasi Alternatif iPhone", "ru": "Активатор альтернативных магазинов iPhone",
            "tr": "Alternatif Uygulama Mağazası Etkinleştirici", "ko": "iPhone 대체 앱 마켓플레이스 활성화",
            "vi": "Trình kích hoạt chợ ứng dụng thay thế iPhone", "th": "ตัวเปิดใช้งานสโตร์ทางเลือกสำหรับ iPhone",
            "hi": "iPhone वैकल्पिक ऐप स्टोर सक्रियक", "uk": "Активатор альтернативних магазинів iPhone",
            "ms": "Pengaktif Gedung Aplikasi Alternatif iPhone",
            "es": "Activador de tiendas alternativas para iPhone", "fr": "Activateur de boutiques alternatives iPhone",
            "pt": "Ativador de lojas alternativas para iPhone", "ja": "iPhone 代替アプリストア有効化ツール",
            "de": "Alternativer App-Marktplatz-Aktivator"
        ],
        "About": [
            "zh": "关于", "zh-Hant": "關於", "id": "Tentang", "ru": "О программе",
            "tr": "Hakkında", "ko": "정보", "vi": "Giới thiệu", "th": "เกี่ยวกับ",
            "hi": "जानकारी", "uk": "Про програму", "ms": "Perihal",
            "es": "Acerca de", "fr": "À propos", "pt": "Sobre", "ja": "情報", "de": "Über"
        ],
        "Ready": [
            "zh": "已就绪", "zh-Hant": "已就緒", "id": "Siap", "ru": "Готово",
            "tr": "Hazır", "ko": "준비됨", "vi": "Sẵn sàng", "th": "พร้อม",
            "hi": "तैयार", "uk": "Готово", "ms": "Sedia",
            "es": "Listo", "fr": "Prêt", "pt": "Pronto", "ja": "準備完了", "de": "Bereit"
        ],
        "Activation": [
            "zh": "激活步骤", "zh-Hant": "啟用步驟", "id": "Aktivasi", "ru": "Активация",
            "tr": "Etkinleştirme", "ko": "활성화", "vi": "Kích hoạt", "th": "การเปิดใช้งาน",
            "hi": "सक्रियण", "uk": "Активація", "ms": "Pengaktifan",
            "es": "Activación", "fr": "Activation", "pt": "Ativação", "ja": "有効化", "de": "Aktivierung"
        ],
        "All set — choose any marketplace below to install": [
            "zh": "已全部激活 — 请在下方选择商店进行安装", "zh-Hant": "已全部啟用 — 請在下方選擇商店進行安裝",
            "id": "Semua siap — pilih toko di bawah untuk memasang", "ru": "Всё готово — выберите магазин ниже для установки",
            "tr": "Tümü hazır — yüklemek için aşağıdan bir mağaza seçin", "ko": "모두 준비됨 — 아래에서 설치할 스토어를 선택하세요",
            "vi": "Hoàn tất — chọn chợ ứng dụng bên dưới để cài đặt", "th": "พร้อมแล้ว — เลือกสโตร์ด้านล่างเพื่อติดตั้ง",
            "hi": "सब तैयार — इंस्टॉल करने के लिए नीचे कोई स्टोर चुनें", "uk": "Усе готово — виберіть магазин нижче",
            "ms": "Semua sedia — pilih mana-mana gedung di bawah",
            "es": "Todo listo — elige una tienda abajo para instalar", "fr": "Tout est prêt — choisissez une boutique ci-dessous",
            "pt": "Tudo pronto — escolha uma loja abaixo para instalar", "ja": "準備完了 — 下のストアから選択してインストール",
            "de": "Alles bereit — wähle unten einen Store aus"
        ],
        "Running Activation...": [
            "zh": "正在自动激活...", "zh-Hant": "正在自動啟用...", "id": "Mengaktifkan otomatis...", "ru": "Активация...",
            "tr": "Etkinleştiriliyor...", "ko": "자동 활성화 중...", "vi": "Đang kích hoạt...", "th": "กำลังเปิดใช้งาน...",
            "hi": "सक्रिय हो रहा है...", "uk": "Активація...", "ms": "Mengaktifkan...",
            "es": "Activando...", "fr": "Activation en cours...", "pt": "Ativando...", "ja": "有効化中...", "de": "Wird aktiviert..."
        ],
        "Enable All Automatically": [
            "zh": "一键自动激活 (1 → 4)", "zh-Hant": "一鍵自動啟用 (1 → 4)",
            "id": "Aktifkan Semua Otomatis (1 → 4)", "ru": "Активировать всё автоматически (1 → 4)",
            "tr": "Tümünü Otomatik Etkinleştir (1 → 4)", "ko": "모두 자동 활성화 (1 → 4)",
            "vi": "Tự động kích hoạt tất cả (1 → 4)", "th": "เปิดใช้งานทั้งหมดอัตโนมัติ (1 → 4)",
            "hi": "सभी स्वचालित रूप से सक्रिय करें (1 → 4)", "uk": "Активувати все автоматично (1 → 4)",
            "ms": "Aktifkan Semua Secara Automatik (1 → 4)",
            "es": "Activar todo automáticamente (1 → 4)", "fr": "Tout activer automatiquement (1 → 4)",
            "pt": "Ativar tudo automaticamente (1 → 4)", "ja": "すべて自動有効化 (1 → 4)", "de": "Alle automatisch aktivieren (1 → 4)"
        ],
        "Retry": [
            "zh": "重试", "zh-Hant": "重試", "id": "Coba Lagi", "ru": "Повторить",
            "tr": "Tekrar Dene", "ko": "다시 시도", "vi": "Thử lại", "th": "ลองอีกครั้ง",
            "hi": "पुनः प्रयास", "uk": "Повторити", "ms": "Cuba Lagi",
            "es": "Reintentar", "fr": "Réessayer", "pt": "Tentar novamente", "ja": "再試行", "de": "Wiederholen"
        ],
        "Not available while a debugger is attached.": [
            "zh": "附加调试器时不可用。", "zh-Hant": "附加除錯器時無法使用。",
            "id": "Tidak tersedia saat debugger terpasang.", "ru": "Недоступно при подключённом отладчике.",
            "tr": "Hata ayıklayıcı bağlıyken kullanılamaz.", "ko": "디버거가 연결된 동안 사용할 수 없습니다.",
            "vi": "Không khả dụng khi đang gắn trình gỡ lỗi.", "th": "ไม่พร้อมใช้งานขณะเชื่อมต่อดีบักเกอร์",
            "hi": "डीबगर जुड़े होने पर उपलब्ध नहीं है।", "uk": "Недоступно з підключеним відладчиком.",
            "ms": "Tidak tersedia semasa penyahpepijat disambungkan.",
            "es": "No disponible con un depurador conectado.", "fr": "Indisponible lorsqu'un débogueur est attaché.",
            "pt": "Indisponível com um depurador conectado.", "ja": "デバッガ接続中は使用できません。", "de": "Bei verbundenem Debugger nicht verfügbar."
        ],
        "Important Notes": [
            "zh": "重要提示", "zh-Hant": "重要提示", "id": "Catatan Penting", "ru": "Важные примечания",
            "tr": "Önemli Notlar", "ko": "중요 안내", "vi": "Lưu ý quan trọng", "th": "หมายเหตุสำคัญ",
            "hi": "महत्वपूर्ण नोट्स", "uk": "Важливі примітки", "ms": "Nota Penting",
            "es": "Notas importantes", "fr": "Notes importantes", "pt": "Notas importantes", "ja": "重要な注意", "de": "Wichtige Hinweise"
        ],
        "Reboots:": [
            "zh": "重启提示：", "zh-Hant": "重新啟動：", "id": "Mulai Ulang:", "ru": "Перезагрузки:",
            "tr": "Yeniden Başlatma:", "ko": "재부팅:", "vi": "Khởi động lại:", "th": "การรีสตาร์ท:",
            "hi": "रीबूट:", "uk": "Перезавантаження:", "ms": "Mula Semula:",
            "es": "Reinicios:", "fr": "Redémarrages :", "pt": "Reinicializações:", "ja": "再起動について:", "de": "Neustarts:"
        ],
        "Harmless if it happens; just retry after booting.": [
            "zh": "若设备重启属正常现象且无害；开机后重试即可。", "zh-Hant": "若裝置重新啟動屬正常現象且無害；開機後重試即可。",
            "id": "Aman jika terjadi; cukup coba lagi setelah menyala.", "ru": "Это безопасно; просто повторите попытку после запуска.",
            "tr": "Olursa zararsızdır; açıldıktan sonra tekrar deneyin.", "ko": "발생해도 무해합니다. 재부팅 후 다시 시도하세요.",
            "vi": "Hoàn toàn bình thường; hãy thử lại sau khi máy khởi động.", "th": "ปลอดภัยหากเกิดขึ้น เพียงลองใหม่หลังเครื่องเปิด",
            "hi": "होने पर यह सुरक्षित है; बूट होने के बाद पुनः प्रयास करें।", "uk": "Це безпечно; просто повторіть після запуску.",
            "ms": "Selamat jika berlaku; cuba semula selepas dihidupkan.",
            "es": "Es normal y sin riesgo; vuelve a intentarlo tras reiniciar.", "fr": "Sans danger si cela arrive ; réessayez après le redémarrage.",
            "pt": "É normal e seguro; tente novamente após reiniciar.", "ja": "発生しても無害です。再起動後にやり直してください。",
            "de": "Unbedenklich; nach dem Neustart einfach erneut versuchen."
        ],
        "Background:": [
            "zh": "后台运行：", "zh-Hant": "背景執行：", "id": "Latar Belakang:", "ru": "В фоне:",
            "tr": "Arka Plan:", "ko": "백그라운드:", "vi": "Chạy nền:", "th": "พื้นหลัง:",
            "hi": "बैकग्राउंड:", "uk": "У фоні:", "ms": "Latar Belakang:",
            "es": "Segundo plano:", "fr": "Arrière-plan :", "pt": "Segundo plano:", "ja": "バックグラウンド:", "de": "Hintergrund:"
        ],
        "Keep UnlockStore open in the background while installing.": [
            "zh": "安装商店和应用期间请将 UnlockStore 保持在后台，勿关闭。", "zh-Hant": "安裝商店與應用程式期間請將 UnlockStore 保持在背景，勿關閉。",
            "id": "Biarkan UnlockStore tetap terbuka di latar belakang saat memasang.", "ru": "Не закрывайте UnlockStore, оставьте его в фоне на время установки.",
            "tr": "Yükleme sırasında UnlockStore'u arka planda açık tutun.", "ko": "설치하는 동안 UnlockStore를 백그라운드에 열어 두세요.",
            "vi": "Giữ UnlockStore chạy nền trong khi cài đặt.", "th": "เปิด UnlockStore ทิ้งไว้ในพื้นหลังระหว่างติดตั้ง",
            "hi": "इंस्टॉल करते समय UnlockStore को बैकग्राउंड में खुला रखें।", "uk": "Залиште UnlockStore у фоні під час встановлення.",
            "ms": "Biarkan UnlockStore terbuka di latar belakang semasa memasang.",
            "es": "Mantén UnlockStore abierto en segundo plano al instalar.", "fr": "Gardez UnlockStore ouvert en arrière-plan pendant l'installation.",
            "pt": "Mantenha o UnlockStore aberto em segundo plano ao instalar.", "ja": "インストール中はUnlockStoreをバックグラウンドで開いたままにしてください。",
            "de": "Lass UnlockStore während der Installation im Hintergrund offen."
        ],
        "When needed:": [
            "zh": "使用时机：", "zh-Hant": "使用時機：", "id": "Kapan Diperlukan:", "ru": "Когда нужно:",
            "tr": "Ne Zaman Gerekli:", "ko": "필요 시점:", "vi": "Khi nào cần:", "th": "เมื่อไรที่ต้องใช้:",
            "hi": "कब आवश्यक:", "uk": "Коли потрібно:", "ms": "Bila Diperlukan:",
            "es": "Cuándo usarlo:", "fr": "Quand l'utiliser :", "pt": "Quando usar:", "ja": "必要な場面:", "de": "Wann nötig:"
        ],
        "Only for installing stores/new apps; installed apps keep working.": [
            "zh": "仅安装商店或新应用时需要；已安装的应用之后可正常运行。", "zh-Hant": "僅安裝商店或新應用程式時需要；已安裝的應用程式之後可正常運作。",
            "id": "Hanya untuk memasang toko/aplikasi baru; aplikasi terpasang tetap berfungsi.", "ru": "Нужно только при установке магазинов и новых приложений; установленные работают дальше.",
            "tr": "Yalnızca mağaza/yeni uygulama yüklerken gerekir; yüklü uygulamalar çalışmaya devam eder.", "ko": "스토어나 새 앱 설치 시에만 필요하며, 설치된 앱은 계속 작동합니다.",
            "vi": "Chỉ cần khi cài chợ/ứng dụng mới; ứng dụng đã cài vẫn hoạt động bình thường.", "th": "ใช้เฉพาะตอนติดตั้งสโตร์/แอปใหม่ แอปที่ลงแล้วใช้งานต่อได้ปกติ",
            "hi": "केवल नए स्टोर/ऐप इंस्टॉल करने के लिए; इंस्टॉल किए गए ऐप काम करते रहेंगे।", "uk": "Потрібно лише для встановлення магазинів/нових додатків; встановлені працюють далі.",
            "ms": "Hanya untuk memasang gedung/aplikasi baharu; aplikasi dipasang terus berfungsi.",
            "es": "Solo al instalar tiendas o apps nuevas; las ya instaladas siguen funcionando.", "fr": "Uniquement pour installer des boutiques/apps ; les apps installées continuent de fonctionner.",
            "pt": "Apenas para instalar lojas/apps novos; apps instalados continuam funcionando.", "ja": "ストアや新規アプリのインストール時のみ必要です。導入済みアプリはそのまま使えます。",
            "de": "Nur beim Installieren von Stores/neuen Apps nötig; installierte Apps laufen weiter."
        ],
        "Initialize Core": [
            "zh": "初始化核心", "zh-Hant": "初始化核心", "id": "Inisialisasi Inti", "ru": "Инициализация ядра",
            "tr": "Çekirdeği Başlat", "ko": "코어 초기화", "vi": "Khởi tạo lõi", "th": "เริ่มต้นคอร์",
            "hi": "कोर प्रारंभ करें", "uk": "Ініціалізація ядра", "ms": "Mulakan Teras",
            "es": "Inicializar núcleo", "fr": "Initialiser le noyau", "pt": "Inicializar núcleo", "ja": "コアを初期化", "de": "Kern initialisieren"
        ],
        "Device profile required": [
            "zh": "需要设备配置文件", "zh-Hant": "需要裝置設定檔", "id": "Profil perangkat diperlukan", "ru": "Требуется профиль устройства",
            "tr": "Cihaz profili gerekli", "ko": "기기 프로필 필요", "vi": "Cần hồ sơ thiết bị", "th": "ต้องใช้โปรไฟล์อุปกรณ์",
            "hi": "डिवाइस प्रोफ़ाइल आवश्यक है", "uk": "Потрібен профіль пристрою", "ms": "Profil peranti diperlukan",
            "es": "Se requiere perfil del dispositivo", "fr": "Profil d'appareil requis", "pt": "Perfil do dispositivo necessário", "ja": "デバイスプロファイルが必要", "de": "Geräteprofil erforderlich"
        ],
        "Completed": [
            "zh": "已完成", "zh-Hant": "已完成", "id": "Selesai", "ru": "Готово",
            "tr": "Tamamlandı", "ko": "완료됨", "vi": "Hoàn tất", "th": "เสร็จสิ้น",
            "hi": "पूर्ण", "uk": "Готово", "ms": "Selesai",
            "es": "Completado", "fr": "Terminé", "pt": "Concluído", "ja": "完了", "de": "Fertig"
        ],
        "Prepare core environment": [
            "zh": "准备核心环境", "zh-Hant": "準備核心環境", "id": "Siapkan lingkungan inti", "ru": "Подготовка среды ядра",
            "tr": "Çekirdek ortamını hazırla", "ko": "코어 환경 준비", "vi": "Chuẩn bị môi trường lõi", "th": "เตรียมสภาพแวดล้อมคอร์",
            "hi": "कोर वातावरण तैयार करें", "uk": "Підготовка середовища ядра", "ms": "Sediakan persekitaran teras",
            "es": "Preparar entorno del núcleo", "fr": "Préparer l'environnement", "pt": "Preparar ambiente do núcleo", "ja": "コア環境を準備", "de": "Kernumgebung vorbereiten"
        ],
        "Start": [
            "zh": "开始", "zh-Hant": "開始", "id": "Mulai", "ru": "Старт",
            "tr": "Başlat", "ko": "시작", "vi": "Bắt đầu", "th": "เริ่ม",
            "hi": "शुरू", "uk": "Старт", "ms": "Mula",
            "es": "Iniciar", "fr": "Démarrer", "pt": "Iniciar", "ja": "開始", "de": "Starten"
        ],
        "Cancel": [
            "zh": "取消", "zh-Hant": "取消", "id": "Batal", "ru": "Отмена",
            "tr": "İptal", "ko": "취소", "vi": "Hủy", "th": "ยกเลิก",
            "hi": "रद्द करें", "uk": "Скасувати", "ms": "Batal",
            "es": "Cancelar", "fr": "Annuler", "pt": "Cancelar", "ja": "キャンセル", "de": "Abbrechen"
        ],
        "Fetching Profile...": [
            "zh": "正在获取配置...", "zh-Hant": "正在取得設定檔...", "id": "Mengambil Profil...", "ru": "Загрузка профиля...",
            "tr": "Profil Alınıyor...", "ko": "프로필 가져오는 중...", "vi": "Đang tải hồ sơ...", "th": "กำลังโหลดโปรไฟล์...",
            "hi": "प्रोफ़ाइल लोड हो रही है...", "uk": "Завантаження профілю...", "ms": "Mendapatkan Profil...",
            "es": "Obteniendo perfil...", "fr": "Récupération...", "pt": "Obtendo perfil...", "ja": "プロファイル取得中...", "de": "Profil laden..."
        ],
        "Fetch Profile": [
            "zh": "获取配置", "zh-Hant": "取得設定檔", "id": "Ambil Profil", "ru": "Загрузить профиль",
            "tr": "Profil Al", "ko": "프로필 가져오기", "vi": "Tải hồ sơ", "th": "โหลดโปรไฟล์",
            "hi": "प्रोफ़ाइल प्राप्त करें", "uk": "Отримати профіль", "ms": "Dapatkan Profil",
            "es": "Obtener perfil", "fr": "Obtenir profil", "pt": "Obter perfil", "ja": "プロファイル取得", "de": "Profil laden"
        ],
        "Session interrupted. Reconnect.": [
            "zh": "会话已中断，请重新连接。", "zh-Hant": "連線已中斷，請重新連線。",
            "id": "Sesi terputus. Sambungkan ulang.", "ru": "Сессия прервана. Переподключитесь.",
            "tr": "Oturum kesildi. Yeniden bağlanın.", "ko": "세션이 중단되었습니다. 다시 연결하세요.",
            "vi": "Phiên bị gián đoạn. Hãy kết nối lại.", "th": "เซสชันถูกขัดจังหวะ กรุณาเชื่อมต่อใหม่",
            "hi": "सत्र बाधित हुआ। पुनः कनेक्ट करें।", "uk": "Сесію перервано. Перепідключіться.",
            "ms": "Sesi terganggu. Sambung semula.",
            "es": "Sesión interrumpida. Reconecta.", "fr": "Session interrompue. Reconnectez.",
            "pt": "Sessão interrompida. Reconecte.", "ja": "セッションが中断されました。再接続してください。", "de": "Sitzung unterbrochen. Neu verbinden."
        ],
        "Connect System": [
            "zh": "连接系统", "zh-Hant": "連線系統", "id": "Hubungkan Sistem", "ru": "Подключить систему",
            "tr": "Sisteme Bağlan", "ko": "시스템 연결", "vi": "Kết nối hệ thống", "th": "เชื่อมต่อระบบ",
            "hi": "सिस्टम कनेक्ट करें", "uk": "Підключити систему", "ms": "Sambung Sistem",
            "es": "Conectar sistema", "fr": "Connecter le système", "pt": "Conectar sistema", "ja": "システムに接続", "de": "System verbinden"
        ],
        "Resuming...": [
            "zh": "正在恢复...", "zh-Hant": "正在恢復...", "id": "Melanjutkan...", "ru": "Возобновление...",
            "tr": "Sürdürülüyor...", "ko": "재개 중...", "vi": "Đang tiếp tục...", "th": "กำลังเชื่อมต่อใหม่...",
            "hi": "पुनः आरंभ...", "uk": "Відновлення...", "ms": "Menyambung...",
            "es": "Reanudando...", "fr": "Reprise...", "pt": "Retomando...", "ja": "再開中...", "de": "Fortsetzen..."
        ],
        "Connecting...": [
            "zh": "连接中...", "zh-Hant": "連線中...", "id": "Menghubungkan...", "ru": "Подключение...",
            "tr": "Bağlanıyor...", "ko": "연결 중...", "vi": "Đang kết nối...", "th": "กำลังเชื่อมต่อ...",
            "hi": "कनेक्ट हो रहा है...", "uk": "Підключення...", "ms": "Menyambung...",
            "es": "Conectando...", "fr": "Connexion...", "pt": "Conectando...", "ja": "接続中...", "de": "Verbinden..."
        ],
        "Connected": [
            "zh": "已连接", "zh-Hant": "已連線", "id": "Terhubung", "ru": "Подключено",
            "tr": "Bağlandı", "ko": "연결됨", "vi": "Đã kết nối", "th": "เชื่อมต่อแล้ว",
            "hi": "कनेक्टेड", "uk": "Підключено", "ms": "Disambungkan",
            "es": "Conectado", "fr": "Connecté", "pt": "Conectado", "ja": "接続済み", "de": "Verbunden"
        ],
        "Attach to SpringBoard": [
            "zh": "连接到 SpringBoard", "zh-Hant": "附加至 SpringBoard", "id": "Hubungkan ke SpringBoard", "ru": "Подключиться к SpringBoard",
            "tr": "SpringBoard'a bağlan", "ko": "SpringBoard에 연결", "vi": "Gắn vào SpringBoard", "th": "เชื่อมต่อไปยัง SpringBoard",
            "hi": "SpringBoard से जुड़ें", "uk": "Підключитися до SpringBoard", "ms": "Sambung ke SpringBoard",
            "es": "Conectar a SpringBoard", "fr": "Attacher à SpringBoard", "pt": "Conectar ao SpringBoard", "ja": "SpringBoardに接続", "de": "Mit SpringBoard verbinden"
        ],
        "Reconnect": [
            "zh": "重连", "zh-Hant": "重連", "id": "Sambung Ulang", "ru": "Повторно",
            "tr": "Yeniden Bağlan", "ko": "재연결", "vi": "Kết nối lại", "th": "เชื่อมต่อใหม่",
            "hi": "पुनः कनेक्ट", "uk": "Перепідключити", "ms": "Sambung Semula",
            "es": "Reconectar", "fr": "Reconnecter", "pt": "Reconectar", "ja": "再接続", "de": "Neu verbinden"
        ],
        "Connect": [
            "zh": "连接", "zh-Hant": "連線", "id": "Hubungkan", "ru": "Подключить",
            "tr": "Bağlan", "ko": "연결", "vi": "Kết nối", "th": "เชื่อมต่อ",
            "hi": "कनेक्ट करें", "uk": "Підключити", "ms": "Sambung",
            "es": "Conectar", "fr": "Connecter", "pt": "Conectar", "ja": "接続", "de": "Verbinden"
        ],
        "Enable Eligibility": [
            "zh": "激活安装资格", "zh-Hant": "啟用安裝資格", "id": "Aktifkan Kelayakan", "ru": "Активировать доступ",
            "tr": "Uygunluğu Etkinleştir", "ko": "자격 활성화", "vi": "Kích hoạt quyền cài đặt", "th": "เปิดใช้งานสิทธิ์",
            "hi": "पात्रता सक्रिय करें", "uk": "Активувати доступ", "ms": "Aktifkan Kelayakan",
            "es": "Activar elegibilidad", "fr": "Activer l'éligibilité", "pt": "Ativar elegibilidade", "ja": "利用資格を有効化", "de": "Berechtigung aktivieren"
        ],
        "Applying": [
            "zh": "正在应用", "zh-Hant": "正在套用", "id": "Menerapkan", "ru": "Применение",
            "tr": "Uygulanıyor", "ko": "적용 중", "vi": "Đang áp dụng", "th": "กำลังดำเนินการ",
            "hi": "लागू हो रहा है", "uk": "Застосування", "ms": "Melaksanakan",
            "es": "Aplicando", "fr": "Application", "pt": "Aplicando", "ja": "適用中", "de": "Wird angewendet"
        ],
        "Enabled": [
            "zh": "已启用", "zh-Hant": "已啟用", "id": "Aktif", "ru": "Включено",
            "tr": "Etkinleştirildi", "ko": "활성화됨", "vi": "Đã bật", "th": "เปิดใช้งานแล้ว",
            "hi": "सक्रिय", "uk": "Увімкнено", "ms": "Diaktifkan",
            "es": "Activado", "fr": "Activé", "pt": "Ativado", "ja": "有効済み", "de": "Aktiviert"
        ],
        "Unlock marketplace eligibility": [
            "zh": "解锁第三方应用商店安装权限", "zh-Hant": "解鎖第三方應用程式商店安裝權限",
            "id": "Buka izin pemasangan toko alternatif", "ru": "Открыть доступ к альтернативным магазинам",
            "tr": "Uygulama mağazası uygunluğunu aç", "ko": "대체 스토어 설치 권한 잠금 해제",
            "vi": "Mở khóa quyền cài đặt chợ ứng dụng", "th": "ปลดล็อกสิทธิ์ติดตั้งสโตร์ทางเลือก",
            "hi": "वैकल्पिक ऐप स्टोर पात्रता अनलॉक करें", "uk": "Відкрити доступ до альтернативних магазинів",
            "ms": "Buka kunci kelayakan gedung aplikasi",
            "es": "Desbloquear permiso de tiendas", "fr": "Débloquer l'éligibilité des boutiques",
            "pt": "Desbloquear elegibilidade das lojas", "ja": "代替ストアのインストール権限を解除", "de": "Marktplatz-Berechtigung freischalten"
        ],
        "Enable": [
            "zh": "启用", "zh-Hant": "啟用", "id": "Aktifkan", "ru": "Включить",
            "tr": "Etkinleştir", "ko": "활성화", "vi": "Bật", "th": "เปิดใช้งาน",
            "hi": "सक्रिय करें", "uk": "Увімкнути", "ms": "Aktifkan",
            "es": "Activar", "fr": "Activer", "pt": "Ativar", "ja": "有効化", "de": "Aktivieren"
        ],
        "Tap to complete store component": [
            "zh": "点击完成商店组件激活", "zh-Hant": "點擊完成商店元件啟用",
            "id": "Ketuk untuk menyelesaikan komponen toko", "ru": "Нажмите для завершения компонента магазина",
            "tr": "Mağaza bileşenini tamamlamak için dokunun", "ko": "스토어 구성 요소를 완료하려면 탭하세요",
            "vi": "Nhấn để hoàn tất thành phần cửa hàng", "th": "แตะเพื่อดำเนินการส่วนประกอบสโตร์ให้เสร็จ",
            "hi": "स्टोर घटक पूरा करने के लिए टैप करें", "uk": "Натисніть для завершення компонента магазину",
            "ms": "Ketik untuk melengkapkan komponen gedung",
            "es": "Toca para completar el componente", "fr": "Touchez pour terminer le composant",
            "pt": "Toque para concluir o componente", "ja": "タップしてストアコンポーネントを完了", "de": "Tippen zum Abschließen der Komponente"
        ],
        "Enable EU / JP store region": [
            "zh": "启用欧盟 / 日本商店区域", "zh-Hant": "啟用歐盟 / 日本商店區域",
            "id": "Aktifkan wilayah toko EU / JP", "ru": "Включить регион магазинов ЕС / Японии",
            "tr": "AB / Japonya mağaza bölgesini aç", "ko": "EU / 일본 스토어 지역 활성화",
            "vi": "Bật khu vực cửa hàng EU / Nhật Bản", "th": "เปิดใช้งานภูมิภาคสโตร์ EU / ญี่ปุ่น",
            "hi": "EU / JP स्टोर क्षेत्र सक्रिय करें", "uk": "Увімкнути регіон магазинів ЄС / Японії",
            "ms": "Aktifkan wilayah gedung EU / JP",
            "es": "Activar región UE / Japón", "fr": "Activer la région UE / Japon",
            "pt": "Ativar região UE / Japão", "ja": "EU / 日本のストア地域を有効化", "de": "EU- / JP-Store-Region aktivieren"
        ],
        "Enable Stores": [
            "zh": "激活商店区域", "zh-Hant": "啟用商店區域", "id": "Aktifkan Toko", "ru": "Включить магазины",
            "tr": "Mağazaları Etkinleştir", "ko": "스토어 활성화", "vi": "Kích hoạt cửa hàng", "th": "เปิดใช้งานสโตร์",
            "hi": "स्टोर सक्रिय करें", "uk": "Увімкнути магазини", "ms": "Aktifkan Gedung",
            "es": "Activar tiendas", "fr": "Activer les boutiques", "pt": "Ativar lojas", "ja": "ストアを有効化", "de": "Stores aktivieren"
        ],
        "Turn on an EU VPN, or open any marketplace below (like AltStore PAL) and tap the green Download button, then return here and tap Retry on Step 4.": [
            "zh": "请开启欧洲 VPN，或打开下方任意商店（如 AltStore PAL）点击绿色 Download 按钮，然后返回此处点击第 4 步的「重试」即可成功。",
            "zh-Hant": "請開啟歐洲 VPN，或打開下方任意商店（如 AltStore PAL）點擊綠色 Download 按鈕，然後返回此處點擊第 4 步的「重試」即可成功。",
            "id": "Nyalakan VPN Eropa, atau buka toko di bawah (seperti AltStore PAL) dan tekan tombol Download hijau, lalu kembali ke sini dan tekan Coba Lagi di Langkah 4.",
            "ru": "Включите европейский VPN или откройте любой магазин ниже (например, AltStore PAL), нажмите зелёную кнопку Download, затем вернитесь и нажмите «Повторить» на шаге 4.",
            "tr": "Bir AB VPN'i açın veya aşağıdan bir mağaza (ör. AltStore PAL) açıp yeşil Download butonuna basın, ardından buraya dönüp 4. adımda Tekrar Dene'ye dokunun.",
            "ko": "유럽 VPN을 켜거나 아래 스토어(예: AltStore PAL)를 열어 초록색 Download 버튼을 누른 뒤, 여기로 돌아와 4단계에서 다시 시도를 누르세요.",
            "vi": "Bật VPN châu Âu hoặc mở một chợ bên dưới (như AltStore PAL), nhấn nút Download màu xanh lá, rồi quay lại đây và nhấn Thử lại ở Bước 4.",
            "th": "เปิด VPN ประเทศในยุโรป หรือเปิดสโตร์ด้านล่าง (เช่น AltStore PAL) แล้วกดปุ่ม Download สีเขียว จากนั้นกลับมาที่นี่แล้วกด ลองอีกครั้ง ในขั้นตอนที่ 4",
            "hi": "EU VPN चालू करें, या नीचे कोई स्टोर (जैसे AltStore PAL) खोलकर हरे Download बटन पर टैप करें, फिर यहाँ लौटकर चरण 4 पर पुनः प्रयास दबाएँ।",
            "uk": "Увімкніть європейський VPN або відкрийте будь-який магазин нижче (напр., AltStore PAL), натисніть зелену кнопку Download, потім поверніться і натисніть Повторити на кроці 4.",
            "ms": "Hidupkan VPN Eropah, atau buka mana-mana gedung di bawah (seperti AltStore PAL) dan tekan butang Download hijau, kemudian kembali dan tekan Cuba Lagi pada Langkah 4.",
            "es": "Activa una VPN europea o abre cualquier tienda abajo (como AltStore PAL), pulsa el botón verde Download, vuelve aquí y pulsa Reintentar en el paso 4.",
            "fr": "Activez un VPN européen, ou ouvrez une boutique ci-dessous (comme AltStore PAL), appuyez sur le bouton vert Download, puis revenez appuyer sur Réessayer à l'étape 4.",
            "pt": "Ative uma VPN europeia ou abra qualquer loja abaixo (como AltStore PAL), toque no botão verde Download, volte aqui e toque em Tentar novamente na etapa 4.",
            "ja": "EUのVPNをオンにするか、下のストア（AltStore PALなど）を開いて緑色のDownloadボタンを押し、戻ってステップ4の「再試行」を押してください。",
            "de": "Aktiviere ein EU-VPN oder öffne unten einen Store (z. B. AltStore PAL), tippe auf den grünen Download-Button und tippe hier bei Schritt 4 auf Wiederholen."
        ],
        "Marketplaces": [
            "zh": "支持的商店", "zh-Hant": "支援的商店", "id": "Toko Aplikasi", "ru": "Магазины",
            "tr": "Mağazalar", "ko": "마켓플레이스", "vi": "Chợ ứng dụng", "th": "สโตร์ที่รองรับ",
            "hi": "मार्केटप्लेस", "uk": "Магазини", "ms": "Gedung Aplikasi",
            "es": "Tiendas", "fr": "Boutiques", "pt": "Lojas", "ja": "ストア一覧", "de": "Marktplätze"
        ],
        "Sources": [
            "zh": "软件源", "zh-Hant": "軟體源", "id": "Sumber", "ru": "Источники",
            "tr": "Kaynaklar", "ko": "소스", "vi": "Nguồn", "th": "แหล่งที่มา",
            "hi": "स्रोत", "uk": "Джерела", "ms": "Sumber",
            "es": "Fuentes", "fr": "Sources", "pt": "Fontes", "ja": "ソース", "de": "Quellen"
        ],
        "Requires an EU VPN (e.g. Sweden) while installing": [
            "zh": "安装期间需连接欧洲 VPN（如瑞典）", "zh-Hant": "安裝期間需連接歐洲 VPN（如瑞典）",
            "id": "Memerlukan VPN Eropa (mis. Swedia) saat memasang", "ru": "Требуется VPN ЕС (напр. Швеция) при установке",
            "tr": "Yükleme sırasında AB VPN (ör. İsveç) gerekir", "ko": "설치 시 유럽 VPN(예: 스웨덴) 필요",
            "vi": "Cần VPN châu Âu (ví dụ Thụy Điển) khi cài đặt", "th": "ต้องใช้ VPN ยุโรป (เช่น สวีเดน) ระหว่างติดตั้ง",
            "hi": "इंस्टॉल करते समय EU VPN (जैसे स्वीडन) आवश्यक", "uk": "Потрібен VPN ЄС (напр. Швеція) під час встановлення",
            "ms": "Memerlukan VPN Eropah (cth. Sweden) semasa memasang",
            "es": "Requiere VPN europea (ej. Suecia) al instalar", "fr": "Nécessite un VPN UE (ex. Suède) à l'installation",
            "pt": "Requer VPN da UE (ex. Suécia) ao instalar", "ja": "インストール時にEUのVPN（スウェーデン等）が必要", "de": "Erfordert EU-VPN (z. B. Schweden) bei der Installation"
        ],
        "Requires a Japan VPN while installing": [
            "zh": "安装期间需连接日本 VPN", "zh-Hant": "安裝期間需連接日本 VPN",
            "id": "Memerlukan VPN Jepang saat memasang", "ru": "Требуется VPN Японии при установке",
            "tr": "Yükleme sırasında Japonya VPN gerekir", "ko": "설치 시 일본 VPN 필요",
            "vi": "Cần VPN Nhật Bản khi cài đặt", "th": "ต้องใช้ VPN ญี่ปุ่นระหว่างติดตั้ง",
            "hi": "इंस्टॉल करते समय जापान VPN आवश्यक", "uk": "Потрібен VPN Японії під час встановлення",
            "ms": "Memerlukan VPN Jepun semasa memasang",
            "es": "Requiere VPN de Japón al instalar", "fr": "Nécessite un VPN Japon à l'installation",
            "pt": "Requer VPN do Japão ao instalar", "ja": "インストール時に日本のVPNが必要", "de": "Erfordert Japan-VPN bei der Installation"
        ],
        "If the Allow sheet shows an error, return here, tap Step 4 again, then reload (↻) on the sheet.": [
            "zh": "如果 Allow 弹窗报错，请返回此处再次点击第 4 步，然后在弹窗上刷新 (↻)。",
            "zh-Hant": "如果 Allow 彈窗報錯，請返回此處再次點擊第 4 步，然後在彈窗上重新整理 (↻)。",
            "id": "Jika jendela Allow error, kembali ke sini, ketuk Langkah 4 lagi, lalu muat ulang (↻).",
            "ru": "Если окно Allow выдаёт ошибку, вернитесь сюда, нажмите шаг 4 ещё раз и обновите (↻).",
            "tr": "Allow ekranı hata verirse buraya dönün, 4. adıma tekrar dokunun ve sayfayı yenileyin (↻).",
            "ko": "Allow 화면에 오류가 나면 여기로 돌아와 4단계를 다시 누른 후 새로고침 (↻) 하세요.",
            "vi": "Nếu bảng Allow báo lỗi, hãy quay lại đây, nhấn Bước 4 lần nữa rồi tải lại (↻).",
            "th": "หากหน้าต่าง Allow แสดงข้อผิดพลาด ให้กลับมาที่นี่ กดขั้นตอนที่ 4 อีกครั้งแล้วโหลดใหม่ (↻)",
            "hi": "यदि Allow शीट त्रुटि दिखाए, तो यहाँ लौटें, चरण 4 फिर से दबाएँ और रीलोड (↻) करें।",
            "uk": "Якщо вікно Allow показує помилку, поверніться сюди, натисніть крок 4 ще раз і оновіть (↻).",
            "ms": "Jika tetingkap Allow menunjukkan ralat, kembali ke sini, ketik Langkah 4 lagi dan muat semula (↻).",
            "es": "Si la ventana Allow da error, vuelve aquí, pulsa el paso 4 de nuevo y recarga (↻).",
            "fr": "Si la fenêtre Allow affiche une erreur, revenez ici, touchez l'étape 4 puis rechargez (↻).",
            "pt": "Se a tela Allow der erro, volte aqui, toque na etapa 4 novamente e recarregue (↻).",
            "ja": "Allow画面でエラーが出たら、ここに戻りステップ4を再度押してから再読み込み (↻) してください。",
            "de": "Falls das Allow-Fenster einen Fehler zeigt, kehre zurück, tippe erneut auf Schritt 4 und lade neu (↻)."
        ],
        "Open": [
            "zh": "打开", "zh-Hant": "開啟", "id": "Buka", "ru": "Открыть",
            "tr": "Aç", "ko": "열기", "vi": "Mở", "th": "เปิด",
            "hi": "खोलें", "uk": "Відкрити", "ms": "Buka",
            "es": "Abrir", "fr": "Ouvrir", "pt": "Abrir", "ja": "開く", "de": "Öffnen"
        ],
        "Open in Safari": [
            "zh": "在 Safari 中打开", "zh-Hant": "在 Safari 中開啟", "id": "Buka di Safari", "ru": "Открыть в Safari",
            "tr": "Safari'de Aç", "ko": "Safari에서 열기", "vi": "Mở bằng Safari", "th": "เปิดใน Safari",
            "hi": "Safari में खोलें", "uk": "Відкрити в Safari", "ms": "Buka dalam Safari",
            "es": "Abrir en Safari", "fr": "Ouvrir dans Safari", "pt": "Abrir no Safari", "ja": "Safariで開く", "de": "In Safari öffnen"
        ],
        "Open in Chrome": [
            "zh": "在 Chrome 中打开", "zh-Hant": "在 Chrome 中開啟", "id": "Buka di Chrome", "ru": "Открыть в Chrome",
            "tr": "Chrome'da Aç", "ko": "Chrome에서 열기", "vi": "Mở bằng Chrome", "th": "เปิดใน Chrome",
            "hi": "Chrome में खोलें", "uk": "Відкрити в Chrome", "ms": "Buka dalam Chrome",
            "es": "Abrir en Chrome", "fr": "Ouvrir dans Chrome", "pt": "Abrir no Chrome", "ja": "Chromeで開く", "de": "In Chrome öffnen"
        ],
        "Copy Link": [
            "zh": "复制链接", "zh-Hant": "複製連結", "id": "Salin Tautan", "ru": "Копировать ссылку",
            "tr": "Bağlantıyı Kopyala", "ko": "링크 복사", "vi": "Sao chép liên kết", "th": "คัดลอกลิงก์",
            "hi": "लिंक कॉपी करें", "uk": "Копіювати посилання", "ms": "Salin Pautan",
            "es": "Copiar enlace", "fr": "Copier le lien", "pt": "Copiar link", "ja": "リンクをコピー", "de": "Link kopieren"
        ],
        "Check your internet connection and retry": [
            "zh": "请检查网络连接后重试", "zh-Hant": "請檢查網路連線後重試",
            "id": "Periksa koneksi internet Anda dan coba lagi", "ru": "Проверьте интернет-соединение и повторите",
            "tr": "İnternet bağlantınızı kontrol edip tekrar deneyin", "ko": "인터넷 연결을 확인하고 다시 시도하세요",
            "vi": "Kiểm tra kết nối mạng và thử lại", "th": "ตรวจสอบการเชื่อมต่ออินเทอร์เน็ตแล้วลองใหม่",
            "hi": "अपना इंटरनेट कनेक्शन जांचें और पुनः प्रयास करें", "uk": "Перевірте підключення до інтернету та повторіть",
            "ms": "Semak sambungan internet anda dan cuba lagi",
            "es": "Comprueba tu conexión e inténtalo de nuevo", "fr": "Vérifiez votre connexion et réessayez",
            "pt": "Verifique sua conexão e tente novamente", "ja": "ネット接続を確認して再試行してください", "de": "Internetverbindung prüfen und erneut versuchen"
        ],
        "Could not connect to eligibility service — check Step 2 and retry": [
            "zh": "无法连接资格服务 — 请检查第 2 步后重试", "zh-Hant": "無法連線至資格服務 — 請檢查第 2 步後重試",
            "id": "Gagal terhubung ke layanan kelayakan — periksa Langkah 2", "ru": "Не удалось подключиться к службе — проверьте шаг 2",
            "tr": "Uygunluk servisine bağlanılamadı — 2. adımı kontrol edin", "ko": "자격 서비스에 연결할 수 없음 — 2단계 확인 후 재시도",
            "vi": "Không kết nối được dịch vụ — kiểm tra Bước 2", "th": "เชื่อมต่อบริการสิทธิ์ไม่ได้ — ตรวจสอบขั้นตอนที่ 2",
            "hi": "पात्रता सेवा से कनेक्ट नहीं हो सका — चरण 2 जांचें", "uk": "Не вдалося підключитися до служби — перевірте крок 2",
            "ms": "Tidak dapat menyambung ke perkhidmatan — semak Langkah 2",
            "es": "No se pudo conectar al servicio — revisa el paso 2", "fr": "Connexion au service impossible — vérifiez l'étape 2",
            "pt": "Falha ao conectar ao serviço — verifique a etapa 2", "ja": "資格サービスに接続できません — ステップ2を確認してください", "de": "Keine Verbindung zum Dienst — Schritt 2 prüfen"
        ],
        "Could not connect to distribution service — tap Retry": [
            "zh": "无法连接分发服务 — 请点击重试", "zh-Hant": "無法連線至分發服務 — 請點擊重試",
            "id": "Gagal terhubung ke layanan distribusi — tekan Coba Lagi", "ru": "Нет связи со службой дистрибуции — повторите",
            "tr": "Dağıtım servisine bağlanılamadı — Tekrar Dene'ye dokunun", "ko": "배포 서비스에 연결할 수 없음 — 다시 시도하세요",
            "vi": "Không kết nối được dịch vụ phân phối — thử lại", "th": "เชื่อมต่อบริการแจกจ่ายไม่ได้ — กดลองอีกครั้ง",
            "hi": "वितरण सेवा से कनेक्ट नहीं हो सका — पुनः प्रयास करें", "uk": "Немає зв'язку зі службою дистрибуції — повторіть",
            "ms": "Gagal menyambung ke perkhidmatan — tekan Cuba Lagi",
            "es": "No se pudo conectar al servicio de distribución — reintenta", "fr": "Connexion au service de distribution impossible — réessayez",
            "pt": "Falha no serviço de distribuição — tente novamente", "ja": "配信サービスに接続できません — 再試行してください", "de": "Verbindung zum Verteilungsdienst fehlgeschlagen — wiederholen"
        ],
        "Distribution override failed — tap Retry": [
            "zh": "分发服务覆盖失败 — 请点击重试", "zh-Hant": "分發服務覆寫失敗 — 請點擊重試",
            "id": "Penggantian distribusi gagal — tekan Coba Lagi", "ru": "Сбой переопределения — нажмите Повторить",
            "tr": "Dağıtım geçersiz kılma başarısız — tekrar deneyin", "ko": "배포 재정의 실패 — 다시 시도하세요",
            "vi": "Ghi đè phân phối thất bại — thử lại", "th": "เขียนทับบริการแจกจ่ายไม่สำเร็จ — กดลองอีกครั้ง",
            "hi": "वितरण ओवरराइड विफल — पुनः प्रयास करें", "uk": "Збій перевизначення — натисніть Повторити",
            "ms": "Gantian pengedaran gagal — tekan Cuba Lagi",
            "es": "Error al anular distribución — reintenta", "fr": "Échec de substitution de distribution — réessayez",
            "pt": "Falha na substituição de distribuição — tente novamente", "ja": "配信の上書きに失敗 — 再試行してください", "de": "Verteilungs-Override fehlgeschlagen — wiederholen"
        ],
        "Open a store in Safari first, then tap Enable": [
            "zh": "请先在 Safari 中打开商店，再点击启用", "zh-Hant": "請先在 Safari 中開啟商店，再點擊啟用",
            "id": "Buka toko di Safari dulu, lalu tekan Aktifkan", "ru": "Сначала откройте магазин в Safari, затем нажмите Включить",
            "tr": "Önce Safari'de bir mağaza açın, sonra Etkinleştir'e basın", "ko": "먼저 Safari에서 스토어를 연 후 활성화를 누르세요",
            "vi": "Mở một chợ trong Safari trước rồi nhấn Bật", "th": "เปิดสโตร์ใน Safari ก่อนแล้วกดเปิดใช้งาน",
            "hi": "पहले Safari में कोई स्टोर खोलें, फिर सक्रिय करें दबाएँ", "uk": "Спочатку відкрийте магазин у Safari, потім Увімкнути",
            "ms": "Buka gedung dalam Safari dahulu, kemudian tekan Aktifkan",
            "es": "Abre primero una tienda en Safari y luego pulsa Activar", "fr": "Ouvrez d'abord une boutique dans Safari, puis touchez Activer",
            "pt": "Abra uma loja no Safari primeiro e depois toque em Ativar", "ja": "先にSafariでストアを開いてから有効化を押してください", "de": "Öffne zuerst einen Store in Safari und tippe auf Aktivieren"
        ],
        "Store card override failed — tap Retry": [
            "zh": "商店卡片覆盖失败 — 请点击重试", "zh-Hant": "商店卡片覆寫失敗 — 請點擊重試",
            "id": "Penggantian kartu toko gagal — tekan Coba Lagi", "ru": "Сбой карточки магазина — нажмите Повторить",
            "tr": "Mağaza kartı geçersiz kılma başarısız — tekrar deneyin", "ko": "스토어 카드 재정의 실패 — 다시 시도하세요",
            "vi": "Ghi đè thẻ cửa hàng thất bại — thử lại", "th": "เขียนทับการ์ดสโตร์ไม่สำเร็จ — กดลองอีกครั้ง",
            "hi": "स्टोर कार्ड ओवरराइड विफल — पुनः प्रयास करें", "uk": "Збій картки магазину — натисніть Повторити",
            "ms": "Gantian kad gedung gagal — tekan Cuba Lagi",
            "es": "Error en tarjeta de tienda — reintenta", "fr": "Échec de la carte boutique — réessayez",
            "pt": "Falha no cartão da loja — tente novamente", "ja": "ストアカードの上書きに失敗 — 再試行してください", "de": "Store-Karten-Override fehlgeschlagen — wiederholen"
        ],
        "Developer": [
            "zh": "开发者", "zh-Hant": "開發者", "id": "Pengembang", "ru": "Разработчик",
            "tr": "Geliştirici", "ko": "개발자", "vi": "Nhà phát triển", "th": "นักพัฒนา",
            "hi": "डेवलपर", "uk": "Розробник", "ms": "Pembangun",
            "es": "Desarrollador", "fr": "Développeur", "pt": "Desenvolvedor", "ja": "開発者", "de": "Entwickler"
        ],
        "Tools & Updates": [
            "zh": "工具与更新", "zh-Hant": "工具與更新", "id": "Alat & Pembaruan", "ru": "Инструменты и обновления",
            "tr": "Araçlar ve Güncellemeler", "ko": "도구 및 업데이트", "vi": "Công cụ & Cập nhật", "th": "เครื่องมือและอัปเดต",
            "hi": "टूल और अपडेट", "uk": "Інструменти та оновлення", "ms": "Alat & Kemas Kini",
            "es": "Herramientas y actualizaciones", "fr": "Outils et mises à jour", "pt": "Ferramentas e atualizações", "ja": "ツールとアップデート", "de": "Tools & Updates"
        ],
        "Device": [
            "zh": "设备信息", "zh-Hant": "裝置資訊", "id": "Perangkat", "ru": "Устройство",
            "tr": "Cihaz", "ko": "기기", "vi": "Thiết bị", "th": "อุปกรณ์",
            "hi": "डिवाइस", "uk": "Пристрій", "ms": "Peranti",
            "es": "Dispositivo", "fr": "Appareil", "pt": "Dispositivo", "ja": "デバイス", "de": "Gerät"
        ],
        "Check for Updates": [
            "zh": "检查更新", "zh-Hant": "檢查更新", "id": "Periksa Pembaruan", "ru": "Проверить обновления",
            "tr": "Güncellemeleri Denetle", "ko": "업데이트 확인", "vi": "Kiểm tra cập nhật", "th": "ตรวจหาอัปเดต",
            "hi": "अपडेट जांचें", "uk": "Перевірити оновлення", "ms": "Semak Kemas Kini",
            "es": "Buscar actualizaciones", "fr": "Vérifier les mises à jour", "pt": "Verificar atualizações", "ja": "アップデートを確認", "de": "Nach Updates suchen"
        ],
        "Download Update": [
            "zh": "下载更新", "zh-Hant": "下載更新", "id": "Unduh Pembaruan", "ru": "Скачать обновление",
            "tr": "Güncellemeyi İndir", "ko": "업데이트 다운로드", "vi": "Tải bản cập nhật", "th": "ดาวน์โหลดอัปเดต",
            "hi": "अपडेट डाउनलोड करें", "uk": "Завантажити оновлення", "ms": "Muat Turun Kemas Kini",
            "es": "Descargar actualización", "fr": "Télécharger la mise à jour", "pt": "Baixar atualização", "ja": "アップデートをダウンロード", "de": "Update herunterladen"
        ],
        "Copy Logs": [
            "zh": "复制日志", "zh-Hant": "複製日誌", "id": "Salin Log", "ru": "Копировать логи",
            "tr": "Günlükleri Kopyala", "ko": "로그 복사", "vi": "Sao chép nhật ký", "th": "คัดลอกบันทึก",
            "hi": "लॉग कॉपी करें", "uk": "Копіювати логи", "ms": "Salin Log",
            "es": "Copiar registros", "fr": "Copier les journaux", "pt": "Copiar logs", "ja": "ログをコピー", "de": "Logs kopieren"
        ],
        "Copied ✓": [
            "zh": "已复制 ✓", "zh-Hant": "已複製 ✓", "id": "Disalin ✓", "ru": "Скопировано ✓",
            "tr": "Kopyalandı ✓", "ko": "복사됨 ✓", "vi": "Đã sao chép ✓", "th": "คัดลอกแล้ว ✓",
            "hi": "कॉपी हो गया ✓", "uk": "Скопійовано ✓", "ms": "Disalin ✓",
            "es": "Copiado ✓", "fr": "Copié ✓", "pt": "Copiado ✓", "ja": "コピー済み ✓", "de": "Kopiert ✓"
        ],
        "Support": [
            "zh": "支持", "zh-Hant": "支援", "id": "Dukungan", "ru": "Поддержка",
            "tr": "Destek", "ko": "지원", "vi": "Hỗ trợ", "th": "สนับสนุน",
            "hi": "सहायता", "uk": "Підтримка", "ms": "Sokongan",
            "es": "Soporte", "fr": "Support", "pt": "Suporte", "ja": "サポート", "de": "Support"
        ],
        "Share UnlockStore": [
            "zh": "分享 UnlockStore", "zh-Hant": "分享 UnlockStore", "id": "Bagikan UnlockStore", "ru": "Поделиться UnlockStore",
            "tr": "UnlockStore'u Paylaş", "ko": "UnlockStore 공유", "vi": "Chia sẻ UnlockStore", "th": "แชร์ UnlockStore",
            "hi": "UnlockStore साझा करें", "uk": "Поділитися UnlockStore", "ms": "Kongsi UnlockStore",
            "es": "Compartir UnlockStore", "fr": "Partager UnlockStore", "pt": "Compartilhar UnlockStore", "ja": "UnlockStoreを共有", "de": "UnlockStore teilen"
        ],
        "Reset UI State": [
            "zh": "重置界面状态", "zh-Hant": "重設介面狀態", "id": "Atur Ulang Tampilan", "ru": "Сбросить интерфейс",
            "tr": "Arayüz Durumunu Sıfırla", "ko": "UI 상태 초기화", "vi": "Đặt lại giao diện", "th": "รีเซ็ตสถานะ UI",
            "hi": "UI स्थिति रीसेट करें", "uk": "Скинути інтерфейс", "ms": "Tetap Semula UI",
            "es": "Restablecer interfaz", "fr": "Réinitialiser l'interface", "pt": "Redefinir interface", "ja": "UI状態をリセット", "de": "UI-Status zurücksetzen"
        ],
        "Done ✓": [
            "zh": "完成 ✓", "zh-Hant": "完成 ✓", "id": "Selesai ✓", "ru": "Готово ✓",
            "tr": "Tamam ✓", "ko": "완료 ✓", "vi": "Xong ✓", "th": "เสร็จสิ้น ✓",
            "hi": "हो गया ✓", "uk": "Готово ✓", "ms": "Selesai ✓",
            "es": "Listo ✓", "fr": "Fait ✓", "pt": "Pronto ✓", "ja": "完了 ✓", "de": "Erledigt ✓"
        ],
        "Credits & Sources": [
            "zh": "致谢与开源项目", "zh-Hant": "致謝與開源專案", "id": "Kredit & Sumber", "ru": "Авторы и источники",
            "tr": "Emeği Geçenler ve Kaynaklar", "ko": "크레딧 및 소스", "vi": "Ghi công & Nguồn", "th": "เครดิตและแหล่งที่มา",
            "hi": "क्रेडिट और स्रोत", "uk": "Подяки та джерела", "ms": "Kredit & Sumber",
            "es": "Créditos y fuentes", "fr": "Crédits et sources", "pt": "Créditos e fontes", "ja": "クレジットとソース", "de": "Credits & Quellen"
        ],
        "Check failed": [
            "zh": "检查失败", "zh-Hant": "檢查失敗", "id": "Gagal memeriksa", "ru": "Ошибка проверки",
            "tr": "Kontrol başarısız", "ko": "확인 실패", "vi": "Kiểm tra thất bại", "th": "ตรวจสอบล้มเหลว",
            "hi": "जांच विफल", "uk": "Помилка перевірки", "ms": "Semakan gagal",
            "es": "Error al comprobar", "fr": "Échec de vérification", "pt": "Falha ao verificar", "ja": "確認に失敗", "de": "Prüfung fehlgeschlagen"
        ],
        "Up to date ✓": [
            "zh": "已是最新版本 ✓", "zh-Hant": "已是最新版本 ✓", "id": "Sudah versi terbaru ✓", "ru": "Актуальная версия ✓",
            "tr": "Güncel ✓", "ko": "최신 버전 ✓", "vi": "Đã cập nhật ✓", "th": "เป็นเวอร์ชันล่าสุด ✓",
            "hi": "अप टू डेट ✓", "uk": "Остання версія ✓", "ms": "Terkini ✓",
            "es": "Actualizado ✓", "fr": "À jour ✓", "pt": "Atualizado ✓", "ja": "最新です ✓", "de": "Aktuell ✓"
        ],
        "Install AltStore PAL first, then tap Add on any source to open it directly in AltStore PAL (or copy its JSON URL).": [
            "zh": "请先安装 AltStore PAL，然后点击任意软件源的「添加」即可直接在 AltStore PAL 中添加（或复制其 JSON 链接）。",
            "zh-Hant": "請先安裝 AltStore PAL，然後點擊任意軟體源的「加入」即可直接在 AltStore PAL 中新增（或複製其 JSON 連結）。",
            "id": "Pasang AltStore PAL dulu, lalu ketuk Tambah di sumber mana saja untuk membukanya langsung di AltStore PAL (atau salin URL JSON).",
            "ru": "Сначала установите AltStore PAL, затем нажмите «Добавить» у любого источника, чтобы открыть его в AltStore PAL (или скопируйте JSON).",
            "tr": "Önce AltStore PAL'ı yükleyin, ardından doğrudan AltStore PAL'a eklemek için herhangi bir kaynağın Ekle butonuna basın (veya JSON bağlantısını kopyalayın).",
            "ko": "먼저 AltStore PAL을 설치한 다음 아무 소스에서 추가를 누르면 AltStore PAL에서 바로 열립니다 (JSON 복사도 가능).",
            "vi": "Cài AltStore PAL trước, sau đó nhấn Thêm ở bất kỳ nguồn nào để mở trực tiếp trong AltStore PAL (hoặc sao chép URL JSON).",
            "th": "ติดตั้ง AltStore PAL ก่อน จากนั้นแตะ เพิ่ม บนแหล่งที่มาใดก็ได้เพื่อเปิดใน AltStore PAL โดยตรง (หรือคัดลอกลิงก์ JSON)",
            "hi": "पहले AltStore PAL इंस्टॉल करें, फिर सीधे AltStore PAL में खोलने के लिए किसी भी स्रोत पर जोड़ें दबाएँ।",
            "uk": "Спочатку встановіть AltStore PAL, потім натисніть Додати біля будь-якого джерела, щоб відкрити його в AltStore PAL.",
            "ms": "Pasang AltStore PAL dahulu, kemudian ketik Tambah pada mana-mana sumber untuk membukanya terus dalam AltStore PAL.",
            "es": "Instala primero AltStore PAL y luego pulsa Añadir en cualquier fuente para abrirla directamente en AltStore PAL (o copia su URL JSON).",
            "fr": "Installez d'abord AltStore PAL, puis touchez Ajouter sur une source pour l'ouvrir dans AltStore PAL (ou copiez son lien JSON).",
            "pt": "Instale o AltStore PAL primeiro e toque em Adicionar em qualquer fonte para abri-la no AltStore PAL (ou copie a URL JSON).",
            "ja": "先にAltStore PALをインストールしてから、各ソースの「追加」を押すと直接AltStore PALに追加できます（JSONのコピーも可能）。",
            "de": "Installiere zuerst AltStore PAL und tippe dann bei einer Quelle auf Hinzufügen, um sie direkt in AltStore PAL zu öffnen."
        ],
        "Browse Official AltStore PAL Directory (76+ Sources)": [
            "zh": "浏览 AltStore PAL 官方目录 (76+ 源)", "zh-Hant": "瀏覽 AltStore PAL 官方目錄 (76+ 源)",
            "id": "Jelajahi Direktori Resmi AltStore PAL (76+)", "ru": "Официальный каталог AltStore PAL (76+)",
            "tr": "Resmi AltStore PAL Dizinine Göz At (76+ Kaynak)", "ko": "공식 AltStore PAL 디렉토리 보기 (76+)",
            "vi": "Xem danh mục AltStore PAL chính thức (76+)", "th": "ดูไดเรกทอรี AltStore PAL อย่างเป็นทางการ (76+)",
            "hi": "आधिकारिक AltStore PAL निर्देशिका देखें (76+)", "uk": "Офіційний каталог AltStore PAL (76+)",
            "ms": "Layari Direktori Rasmi AltStore PAL (76+)",
            "es": "Explorar directorio oficial de AltStore PAL (76+)", "fr": "Parcourir le répertoire AltStore PAL (76+ sources)",
            "pt": "Explorar diretório oficial AltStore PAL (76+ fontes)", "ja": "公式 AltStore PAL ディレクトリを見る (76+ ソース)", "de": "Offizielles AltStore PAL-Verzeichnis durchsuchen (76+)"
        ],
        "AltStore PAL Sources": [
            "zh": "AltStore PAL 软件源", "zh-Hant": "AltStore PAL 軟體源", "id": "Sumber AltStore PAL", "ru": "Источники AltStore PAL",
            "tr": "AltStore PAL Kaynakları", "ko": "AltStore PAL 소스", "vi": "Nguồn AltStore PAL", "th": "แหล่งที่มา AltStore PAL",
            "hi": "AltStore PAL स्रोत", "uk": "Джерела AltStore PAL", "ms": "Sumber AltStore PAL",
            "es": "Fuentes de AltStore PAL", "fr": "Sources AltStore PAL", "pt": "Fontes AltStore PAL", "ja": "AltStore PAL ソース", "de": "AltStore PAL-Quellen"
        ],
        "Done": [
            "zh": "完成", "zh-Hant": "完成", "id": "Selesai", "ru": "Готово",
            "tr": "Bitti", "ko": "완료", "vi": "Xong", "th": "เสร็จสิ้น",
            "hi": "पूर्ण", "uk": "Готово", "ms": "Selesai",
            "es": "Listo", "fr": "Terminé", "pt": "Concluído", "ja": "完了", "de": "Fertig"
        ],
        "Add": [
            "zh": "添加", "zh-Hant": "加入", "id": "Tambah", "ru": "Добавить",
            "tr": "Ekle", "ko": "추가", "vi": "Thêm", "th": "เพิ่ม",
            "hi": "जोड़ें", "uk": "Додати", "ms": "Tambah",
            "es": "Añadir", "fr": "Ajouter", "pt": "Adicionar", "ja": "追加", "de": "Hinzufügen"
        ],
        "Download": [
            "zh": "下载", "zh-Hant": "下載", "id": "Unduh", "ru": "Скачать",
            "tr": "İndir", "ko": "다운로드", "vi": "Tải xuống", "th": "ดาวน์โหลด",
            "hi": "डाउनलोड", "uk": "Завантажити", "ms": "Muat Turun",
            "es": "Descargar", "fr": "Télécharger", "pt": "Baixar", "ja": "ダウンロード", "de": "Laden"
        ],
        "Activating... keep UnlockStore open": [
            "zh": "正在激活... 请保持 UnlockStore 打开", "zh-Hant": "正在啟用... 請保持 UnlockStore 開啟",
            "id": "Mengaktifkan... biarkan UnlockStore terbuka", "ru": "Активация... не закрывайте UnlockStore",
            "tr": "Etkinleştiriliyor... UnlockStore'u açık tutun", "ko": "활성화 중... UnlockStore를 열어 두세요",
            "vi": "Đang kích hoạt... giữ UnlockStore mở", "th": "กำลังเปิดใช้งาน... เปิด UnlockStore ทิ้งไว้",
            "hi": "सक्रिय हो रहा है... UnlockStore खुला रखें", "uk": "Активація... тримайте UnlockStore відкритим",
            "ms": "Mengaktifkan... biarkan UnlockStore terbuka",
            "es": "Activando... mantén UnlockStore abierto", "fr": "Activation... gardez UnlockStore ouvert",
            "pt": "Ativando... mantenha o UnlockStore aberto", "ja": "有効化中... UnlockStoreを開いたままにしてください", "de": "Wird aktiviert... UnlockStore offen lassen"
        ],
        "Open any store, tap green Download, then return and tap Retry": [
            "zh": "打开任意商店并点击绿色 Download，然后返回点击重试", "zh-Hant": "開啟任意商店並點擊綠色 Download，然後返回點擊重試",
            "id": "Buka toko mana saja, tekan Download hijau, lalu kembali dan tekan Coba Lagi", "ru": "Откройте любой магазин, нажмите зелёную Download, затем Повторить",
            "tr": "Bir mağaza açıp yeşil Download'a basın, sonra dönüp Tekrar Dene'ye basın", "ko": "스토어를 열어 초록색 Download를 누른 뒤 돌아와 다시 시도를 누르세요",
            "vi": "Mở một chợ, nhấn Download xanh lá, rồi quay lại nhấn Thử lại", "th": "เปิดสโตร์ใดก็ได้ กด Download สีเขียว แล้วกลับมาลองอีกครั้ง",
            "hi": "कोई स्टोर खोलें, हरा Download दबाएँ, फिर लौटकर पुनः प्रयास दबाएँ", "uk": "Відкрийте магазин, натисніть зелену Download, потім Повторити",
            "ms": "Buka mana-mana gedung, tekan Download hijau, kemudian tekan Cuba Lagi",
            "es": "Abre una tienda, pulsa Download verde, vuelve y pulsa Reintentar", "fr": "Ouvrez une boutique, touchez Download vert, revenez et réessayez",
            "pt": "Abra uma loja, toque em Download verde, volte e tente novamente", "ja": "ストアを開いて緑のDownloadを押し、戻って再試行を押してください", "de": "Öffne einen Store, tippe auf grünes Download, kehre zurück"
        ],
        "Awesome! Choose your store below and keep UnlockStore in background": [
            "zh": "太棒了！请在下方选择商店，安装期间保持 UnlockStore 在后台运行", "zh-Hant": "太棒了！請在下方選擇商店，安裝期間保持 UnlockStore 在背景執行",
            "id": "Mantap! Pilih toko di bawah dan biarkan UnlockStore di latar belakang", "ru": "Отлично! Выберите магазин ниже и оставьте UnlockStore в фоне",
            "tr": "Harika! Aşağıdan mağazanızı seçin ve UnlockStore'u arka planda tutun", "ko": "좋아요! 아래에서 스토어를 선택하고 UnlockStore를 백그라운드에 두세요",
            "vi": "Tuyệt vời! Chọn chợ bên dưới và giữ UnlockStore chạy nền", "th": "ยอดเยี่ยม! เลือกสโตร์ด้านล่างและเปิด UnlockStore ทิ้งไว้",
            "hi": "बढ़िया! नीचे अपना स्टोर चुनें और UnlockStore को बैकग्राउंड में रखें", "uk": "Чудово! Виберіть магазин нижче і тримайте UnlockStore у фоні",
            "ms": "Hebat! Pilih gedung di bawah dan biarkan UnlockStore di latar belakang",
            "es": "¡Genial! Elige tu tienda abajo y mantén UnlockStore en segundo plano", "fr": "Parfait ! Choisissez votre boutique ci-dessous et gardez UnlockStore en arrière-plan",
            "pt": "Ótimo! Escolha sua loja abaixo e deixe o UnlockStore em segundo plano", "ja": "準備完了！下のストアを選び、UnlockStoreをバックグラウンドに保ってください", "de": "Super! Wähle unten deinen Store und lass UnlockStore im Hintergrund"
        ],
        "Tap Enable All Automatically and wait until all steps finish": [
            "zh": "点击「一键自动激活」并等待所有步骤完成", "zh-Hant": "點擊「一鍵自動啟用」並等待所有步驟完成",
            "id": "Ketuk Aktifkan Semua Otomatis dan tunggu hingga semua langkah selesai", "ru": "Нажмите «Активировать всё» и дождитесь завершения шагов",
            "tr": "Tümünü Otomatik Etkinleştir'e dokunun ve adımların bitmesini bekleyin", "ko": "모두 자동 활성화를 누르고 모든 단계가 끝날 때까지 기다리세요",
            "vi": "Nhấn Tự động kích hoạt tất cả và đợi các bước hoàn tất", "th": "แตะเปิดใช้งานทั้งหมดอัตโนมัติแล้วรอจนครบทุกขั้นตอน",
            "hi": "सभी स्वचालित सक्रिय करें पर टैप करें और चरण पूरे होने तक प्रतीक्षा करें", "uk": "Натисніть Активувати все автоматично і зачекайте",
            "ms": "Ketik Aktifkan Semua Automatik dan tunggu semua langkah selesai",
            "es": "Pulsa Activar todo automáticamente y espera a que termine", "fr": "Touchez Tout activer automatiquement et patientez",
            "pt": "Toque em Ativar tudo automaticamente e aguarde", "ja": "「すべて自動有効化」を押して完了までお待ちください", "de": "Tippe auf Alle automatisch aktivieren und warte bis zum Ende"
        ],
        "Re-activate": [
            "zh": "重新激活", "zh-Hant": "重新啟用", "id": "Aktifkan Ulang", "ru": "Обновить",
            "tr": "Yenile", "ko": "재활성화", "vi": "Kích hoạt lại", "th": "เปิดใช้งานใหม่",
            "hi": "पुनः सक्रिय करें", "uk": "Оновити", "ms": "Aktifkan Semula",
            "es": "Reactivar", "fr": "Réactiver", "pt": "Reativar", "ja": "再有効化", "de": "Neu aktivieren"
        ],
        "Games, apps & older versions": [
            "zh": "游戏、应用和旧版本", "zh-Hant": "遊戲、應用程式與舊版本",
            "id": "Game, aplikasi & versi lama", "ru": "Игры, приложения и старые версии",
            "tr": "Oyunlar, uygulamalar ve eski sürümler", "ko": "게임, 앱 및 이전 버전",
            "vi": "Trò chơi, ứng dụng & phiên bản cũ", "th": "เกม แอป และเวอร์ชันเก่า",
            "hi": "गेम, ऐप और पुराने संस्करण", "uk": "Ігри, додатки та старі версії",
            "ms": "Permainan, aplikasi & versi lama",
            "es": "Juegos, apps y versiones antiguas", "fr": "Jeux, apps et anciennes versions",
            "pt": "Jogos, apps e versões antigas", "ja": "ゲーム・アプリ・旧バージョン", "de": "Spiele, Apps & ältere Versionen"
        ],
        "Exclusive iPhone apps & games": [
            "zh": "iPhone 独家应用与游戏", "zh-Hant": "iPhone 獨家應用程式與遊戲",
            "id": "Aplikasi & game eksklusif iPhone", "ru": "Эксклюзивные приложения и игры для iPhone",
            "tr": "Özel iPhone uygulamaları ve oyunları", "ko": "iPhone 독점 앱 및 게임",
            "vi": "Ứng dụng & trò chơi độc quyền iPhone", "th": "แอปและเกมพิเศษสำหรับ iPhone",
            "hi": "विशेष iPhone ऐप और गेम", "uk": "Ексклюзивні додатки та ігри для iPhone",
            "ms": "Aplikasi & permainan eksklusif iPhone",
            "es": "Apps y juegos exclusivos para iPhone", "fr": "Apps et jeux exclusifs iPhone",
            "pt": "Apps e jogos exclusivos para iPhone", "ja": "iPhone限定のアプリ・ゲーム", "de": "Exklusive iPhone-Apps & Spiele"
        ],
        "Unmark Installed": [
            "zh": "取消已安装标记", "zh-Hant": "取消已安裝標記", "id": "Hapus Tanda Terpasang", "ru": "Снять отметку",
            "tr": "Yüklü İşaretini Kaldır", "ko": "설치됨 표시 해제", "vi": "Bỏ đánh dấu đã cài", "th": "ยกเลิกเครื่องหมายติดตั้งแล้ว",
            "hi": "इंस्टॉल चिह्न हटाएं", "uk": "Зняти позначку", "ms": "Nyahanda Dipasang",
            "es": "Desmarcar instalado", "fr": "Décocher installé", "pt": "Desmarcar instalado", "ja": "インストール済みを解除", "de": "Markierung entfernen"
        ],
        "Mark Installed ✓": [
            "zh": "标记为已安装 ✓", "zh-Hant": "標記為已安裝 ✓", "id": "Tandai Terpasang ✓", "ru": "Отметить установленным ✓",
            "tr": "Yüklü İşaretle ✓", "ko": "설치됨 표시 ✓", "vi": "Đánh dấu đã cài ✓", "th": "ทำเครื่องหมายติดตั้งแล้ว ✓",
            "hi": "इंस्टॉल चिह्नित करें ✓", "uk": "Позначити встановленим ✓", "ms": "Tanda Dipasang ✓",
            "es": "Marcar instalado ✓", "fr": "Marquer installé ✓", "pt": "Marcar instalado ✓", "ja": "インストール済みにする ✓", "de": "Als installiert markieren ✓"
        ],
        "Theme Color": [
            "zh": "主题颜色", "zh-Hant": "主題顏色", "id": "Warna Tema", "ru": "Цвет темы",
            "tr": "Tema Rengi", "ko": "테마 색상", "vi": "Màu chủ đề", "th": "สีธีม",
            "hi": "थीम रंग", "uk": "Колір теми", "ms": "Warna Tema",
            "es": "Color del tema", "fr": "Couleur du thème", "pt": "Cor do tema", "ja": "テーマカラー", "de": "Themenfarbe"
        ],
        "Quick FAQ": [
            "zh": "常见问题", "zh-Hant": "常見問題", "id": "FAQ Cepat", "ru": "Быстрые ответы",
            "tr": "Hızlı SSS", "ko": "빠른 FAQ", "vi": "Hỏi đáp nhanh", "th": "คำถามที่พบบ่อย",
            "hi": "त्वरित FAQ", "uk": "Швидкі відповіді", "ms": "Soalan Lazim",
            "es": "Preguntas rápidas", "fr": "FAQ rapide", "pt": "FAQ rápido", "ja": "よくある質問", "de": "Schnelle FAQ"
        ],
        "Step 4 failed?": [
            "zh": "第 4 步失败？", "zh-Hant": "第 4 步失敗？", "id": "Langkah 4 gagal?", "ru": "Шаг 4 не сработал?",
            "tr": "4. adım başarısız mı?", "ko": "4단계가 실패했나요?", "vi": "Bước 4 bị lỗi?", "th": "ขั้นตอนที่ 4 ล้มเหลว?",
            "hi": "चरण 4 विफल?", "uk": "Крок 4 не спрацював?", "ms": "Langkah 4 gagal?",
            "es": "¿Falló el paso 4?", "fr": "Échec à l'étape 4 ?", "pt": "Etapa 4 falhou?", "ja": "ステップ4が失敗しましたか？", "de": "Schritt 4 fehlgeschlagen?"
        ],
        "Turn on an EU VPN or open AltStore PAL, tap green Download, then return and tap Retry.": [
            "zh": "开启欧洲 VPN 或打开 AltStore PAL 点击绿色 Download，然后返回点击重试。", "zh-Hant": "開啟歐洲 VPN 或開啟 AltStore PAL 點擊綠色 Download，然後返回點擊重試。",
            "id": "Aktifkan VPN Eropa atau buka AltStore PAL, tekan Download hijau, lalu kembali dan Coba Lagi.", "ru": "Включите VPN ЕС или откройте AltStore PAL, нажмите Download, затем Повторить.",
            "tr": "AB VPN açın veya AltStore PAL'da yeşil Download'a basın, dönüp Tekrar Dene'ye basın.", "ko": "유럽 VPN을 켜거나 AltStore PAL에서 Download를 누른 뒤 돌아와 다시 시도를 누르세요.",
            "vi": "Bật VPN châu Âu hoặc mở AltStore PAL, nhấn Download xanh lá rồi Thử lại.", "th": "เปิด VPN ยุโรปหรือเปิด AltStore PAL กด Download สีเขียวแล้วกลับมาลองใหม่",
            "hi": "EU VPN चालू करें या AltStore PAL में हरा Download दबाएँ, फिर लौटकर पुनः प्रयास करें।", "uk": "Увімкніть VPN ЄС або відкрийте AltStore PAL, натисніть Download, потім Повторити.",
            "ms": "Hidupkan VPN Eropah atau buka AltStore PAL, tekan Download hijau dan Cuba Lagi.",
            "es": "Activa VPN europea o abre AltStore PAL, pulsa Download verde y reintenta.", "fr": "Activez un VPN UE ou ouvrez AltStore PAL, touchez Download vert et réessayez.",
            "pt": "Ative uma VPN europeia ou abra a AltStore PAL, toque em Download verde e tente novamente.", "ja": "EU VPNをオンにするかAltStore PALで緑のDownloadを押し、戻って再試行してください。", "de": "EU-VPN aktivieren oder AltStore PAL öffnen, Download tippen und wiederholen."
        ],
        "When is VPN needed?": [
            "zh": "何时需要 VPN？", "zh-Hant": "何時需要 VPN？", "id": "Kapan butuh VPN?", "ru": "Когда нужен VPN?",
            "tr": "VPN ne zaman gerekir?", "ko": "VPN은 언제 필요한가요?", "vi": "Khi nào cần VPN?", "th": "ต้องใช้ VPN เมื่อไร?",
            "hi": "VPN कब चाहिए?", "uk": "Коли потрібен VPN?", "ms": "Bila perlu VPN?",
            "es": "¿Cuándo usar VPN?", "fr": "Quand faut-il un VPN ?", "pt": "Quando usar VPN?", "ja": "VPNはいつ必要ですか？", "de": "Wann ist ein VPN nötig?"
        ],
        "Epic Games & Skich need an EU VPN (Sweden); App Arena & DMM need a Japan VPN.": [
            "zh": "Epic Games 和 Skich 需要欧洲 VPN（瑞典）；App Arena 和 DMM 需要日本 VPN。", "zh-Hant": "Epic Games 與 Skich 需要歐洲 VPN（瑞典）；App Arena 與 DMM 需要日本 VPN。",
            "id": "Epic Games & Skich butuh VPN Eropa (Swedia); App Arena & DMM butuh VPN Jepang.", "ru": "Epic Games и Skich нужен VPN ЕС (Швеция); App Arena и DMM — VPN Японии.",
            "tr": "Epic Games ve Skich AB VPN (İsveç); App Arena ve DMM Japonya VPN gerektirir.", "ko": "Epic Games와 Skich는 유럽 VPN(스웨덴), App Arena와 DMM은 일본 VPN이 필요합니다.",
            "vi": "Epic Games & Skich cần VPN châu Âu (Thụy Điển); App Arena & DMM cần VPN Nhật.", "th": "Epic Games และ Skich ใช้ VPN ยุโรป (สวีเดน); App Arena และ DMM ใช้ VPN ญี่ปุ่น",
            "hi": "Epic Games और Skich के लिए EU VPN (स्वीडन); App Arena और DMM के लिए जापान VPN चाहिए।", "uk": "Epic Games і Skich потрібен VPN ЄС (Швеція); App Arena і DMM — VPN Японії.",
            "ms": "Epic Games & Skich perlukan VPN Eropah (Sweden); App Arena & DMM perlukan VPN Jepun.",
            "es": "Epic Games y Skich requieren VPN europea (Suecia); App Arena y DMM VPN de Japón.", "fr": "Epic Games et Skich nécessitent un VPN UE (Suède) ; App Arena et DMM un VPN Japon.",
            "pt": "Epic Games e Skich precisam de VPN UE (Suécia); App Arena e DMM de VPN do Japão.", "ja": "Epic GamesとSkichはEU VPN（スウェーデン）、App ArenaとDMMは日本VPNが必要です。", "de": "Epic Games & Skich brauchen EU-VPN (Schweden); App Arena & DMM Japan-VPN."
        ],
        "Custom source URL (.json)...": [
            "zh": "自定义源链接 (.json)...", "zh-Hant": "自訂來源連結 (.json)...", "id": "URL sumber kustom (.json)...", "ru": "Своя ссылка источника (.json)...",
            "tr": "Özel kaynak bağlantısı (.json)...", "ko": "사용자 지정 소스 URL (.json)...", "vi": "URL nguồn tùy chỉnh (.json)...", "th": "ลิงก์แหล่งที่มากำหนดเอง (.json)...",
            "hi": "कस्टम स्रोत URL (.json)...", "uk": "Власне посилання джерела (.json)...", "ms": "URL sumber tersuai (.json)...",
            "es": "URL de fuente personalizada (.json)...", "fr": "URL de source personnalisée (.json)...", "pt": "URL de fonte personalizada (.json)...", "ja": "カスタムソースURL (.json)...", "de": "Eigene Quellen-URL (.json)..."
        ],
        "Search sources...": [
            "zh": "搜索软件源...", "zh-Hant": "搜尋軟體源...", "id": "Cari sumber...", "ru": "Поиск источников...",
            "tr": "Kaynaklarda ara...", "ko": "소스 검색...", "vi": "Tìm kiếm nguồn...", "th": "ค้นหาแหล่งที่มา...",
            "hi": "स्रोत खोजें...", "uk": "Пошук джерел...", "ms": "Cari sumber...",
            "es": "Buscar fuentes...", "fr": "Rechercher des sources...", "pt": "Buscar fontes...", "ja": "ソースを検索...", "de": "Quellen durchsuchen..."
        ],
        "All": [
            "zh": "全部", "zh-Hant": "全部", "id": "Semua", "ru": "Все",
            "tr": "Tümü", "ko": "전체", "vi": "Tất cả", "th": "ทั้งหมด",
            "hi": "सभी", "uk": "Усі", "ms": "Semua",
            "es": "Todas", "fr": "Toutes", "pt": "Todas", "ja": "すべて", "de": "Alle"
        ],
        "Games": [
            "zh": "游戏", "zh-Hant": "遊戲", "id": "Game", "ru": "Игры",
            "tr": "Oyunlar", "ko": "게임", "vi": "Trò chơi", "th": "เกม",
            "hi": "गेम", "uk": "Ігри", "ms": "Permainan",
            "es": "Juegos", "fr": "Jeux", "pt": "Jogos", "ja": "ゲーム", "de": "Spiele"
        ],
        "Emulators": [
            "zh": "模拟器", "zh-Hant": "模擬器", "id": "Emulator", "ru": "Эмуляторы",
            "tr": "Emülatörler", "ko": "에뮬레이터", "vi": "Giả lập", "th": "อีมูเลเตอร์",
            "hi": "एमुलेटर", "uk": "Емулятори", "ms": "Emulator",
            "es": "Emuladores", "fr": "Émulateurs", "pt": "Emuladores", "ja": "エミュレータ", "de": "Emulatoren"
        ],
        "Media": [
            "zh": "媒体", "zh-Hant": "媒體", "id": "Media", "ru": "Медиа",
            "tr": "Medya", "ko": "미디어", "vi": "Đa phương tiện", "th": "มีเดีย",
            "hi": "मीडिया", "uk": "Медіа", "ms": "Media",
            "es": "Multimedia", "fr": "Médias", "pt": "Mídia", "ja": "メディア", "de": "Medien"
        ],
        "Tools": [
            "zh": "工具", "zh-Hant": "工具", "id": "Alat", "ru": "Инструменты",
            "tr": "Araçlar", "ko": "도구", "vi": "Công cụ", "th": "เครื่องมือ",
            "hi": "टूल", "uk": "Інструменти", "ms": "Alat",
            "es": "Herramientas", "fr": "Outils", "pt": "Ferramentas", "ja": "ツール", "de": "Tools"
        ],
        "Pinned ★": [
            "zh": "已收藏 ★", "zh-Hant": "已收藏 ★", "id": "Favorit ★", "ru": "Избранное ★",
            "tr": "Sabitlenen ★", "ko": "즐겨찾기 ★", "vi": "Đã ghim ★", "th": "ปักหมุด ★",
            "hi": "पिन किए गए ★", "uk": "Вибране ★", "ms": "Disemat ★",
            "es": "Fijadas ★", "fr": "Épinglées ★", "pt": "Fixadas ★", "ja": "お気に入り ★", "de": "Favoriten ★"
        ],
        "No matching sources": [
            "zh": "没有匹配的软件源", "zh-Hant": "沒有符合的軟體源", "id": "Tidak ada sumber yang cocok", "ru": "Источники не найдены",
            "tr": "Eşleşen kaynak yok", "ko": "일치하는 소스 없음", "vi": "Không có nguồn phù hợp", "th": "ไม่พบแหล่งที่มาที่ตรงกัน",
            "hi": "कोई मिलान स्रोत नहीं", "uk": "Джерела не знайдено", "ms": "Tiada sumber yang sepadan",
            "es": "No hay fuentes coincidentes", "fr": "Aucune source correspondante", "pt": "Nenhuma fonte correspondente", "ja": "一致するソースがありません", "de": "Keine passenden Quellen"
        ],
        "AltStore PAL Not Installed": [
            "zh": "未安装 AltStore PAL", "zh-Hant": "未安裝 AltStore PAL", "id": "AltStore PAL Belum Terpasang", "ru": "AltStore PAL не установлен",
            "tr": "AltStore PAL Yüklü Değil", "ko": "AltStore PAL이 설치되지 않음", "vi": "Chưa cài AltStore PAL", "th": "ยังไม่ได้ติดตั้ง AltStore PAL",
            "hi": "AltStore PAL इंस्टॉल नहीं है", "uk": "AltStore PAL не встановлено", "ms": "AltStore PAL Tidak Dipasang",
            "es": "AltStore PAL no instalado", "fr": "AltStore PAL non installé", "pt": "AltStore PAL não instalado", "ja": "AltStore PALが未インストール", "de": "AltStore PAL nicht installiert"
        ],
        "Download AltStore PAL": [
            "zh": "下载 AltStore PAL", "zh-Hant": "下載 AltStore PAL", "id": "Unduh AltStore PAL", "ru": "Скачать AltStore PAL",
            "tr": "AltStore PAL'ı İndir", "ko": "AltStore PAL 다운로드", "vi": "Tải AltStore PAL", "th": "ดาวน์โหลด AltStore PAL",
            "hi": "AltStore PAL डाउनलोड करें", "uk": "Завантажити AltStore PAL", "ms": "Muat Turun AltStore PAL",
            "es": "Descargar AltStore PAL", "fr": "Télécharger AltStore PAL", "pt": "Baixar AltStore PAL", "ja": "AltStore PALをダウンロード", "de": "AltStore PAL laden"
        ],
        "AltStore PAL does not appear to be installed on your device. Install it first, then add sources.": [
            "zh": "您的设备似乎尚未安装 AltStore PAL，请先安装后再添加软件源。", "zh-Hant": "您的裝置似乎尚未安裝 AltStore PAL，請先安裝後再新增軟體源。",
            "id": "AltStore PAL tampaknya belum terpasang di perangkat Anda. Pasang dulu lalu tambahkan sumber.", "ru": "Похоже, AltStore PAL не установлен. Сначала установите его, затем добавляйте источники.",
            "tr": "Cihazınızda AltStore PAL yüklü görünmüyor. Önce yükleyin, sonra kaynak ekleyin.", "ko": "기기에 AltStore PAL이 설치되어 있지 않은 것 같습니다. 먼저 설치한 후 소스를 추가하세요.",
            "vi": "Có vẻ AltStore PAL chưa được cài trên thiết bị. Hãy cài trước rồi thêm nguồn.", "th": "ดูเหมือนว่ายังไม่ได้ติดตั้ง AltStore PAL บนอุปกรณ์ของคุณ กรุณาติดตั้งก่อน",
            "hi": "ऐसा लगता है कि आपके डिवाइस पर AltStore PAL इंस्टॉल नहीं है। पहले इसे इंस्टॉल करें।", "uk": "Схоже, AltStore PAL не встановлено. Спочатку встановіть його.",
            "ms": "AltStore PAL nampaknya tidak dipasang pada peranti anda. Pasang dahulu.",
            "es": "Parece que AltStore PAL no está instalado en tu dispositivo. Instálalo primero.", "fr": "AltStore PAL ne semble pas installé sur votre appareil. Installez-le d'abord.",
            "pt": "A AltStore PAL não parece estar instalada no dispositivo. Instale-a primeiro.", "ja": "デバイスにAltStore PALがインストールされていないようです。先にインストールしてください。", "de": "AltStore PAL scheint nicht installiert zu sein. Installiere es zuerst."
        ],
        "Add in AltStore PAL": [
            "zh": "在 AltStore PAL 中添加", "zh-Hant": "在 AltStore PAL 中加入", "id": "Tambah di AltStore PAL", "ru": "Добавить в AltStore PAL",
            "tr": "AltStore PAL'a Ekle", "ko": "AltStore PAL에 추가", "vi": "Thêm vào AltStore PAL", "th": "เพิ่มใน AltStore PAL",
            "hi": "AltStore PAL में जोड़ें", "uk": "Додати в AltStore PAL", "ms": "Tambah dalam AltStore PAL",
            "es": "Añadir en AltStore PAL", "fr": "Ajouter dans AltStore PAL", "pt": "Adicionar no AltStore PAL", "ja": "AltStore PALに追加", "de": "In AltStore PAL hinzufügen"
        ],
        "Unpin": [
            "zh": "取消收藏", "zh-Hant": "取消收藏", "id": "Lepas Sematan", "ru": "Открепить",
            "tr": "Sabitlemeyi Kaldır", "ko": "고정 해제", "vi": "Bỏ ghim", "th": "เลิกปักหมุด",
            "hi": "अनपिन करें", "uk": "Відкріпити", "ms": "Nyahsemat",
            "es": "Desfijar", "fr": "Désépingler", "pt": "Desafixar", "ja": "ピン解除", "de": "Lösen"
        ],
        "Pin to Favorites ★": [
            "zh": "收藏到置顶 ★", "zh-Hant": "收藏至精選 ★", "id": "Sematkan ke Favorit ★", "ru": "В избранное ★",
            "tr": "Favorilere Sabitle ★", "ko": "즐겨찾기에 고정 ★", "vi": "Ghim vào yêu thích ★", "th": "ปักหมุดในรายการโปรด ★",
            "hi": "पसंदीदा में पिन करें ★", "uk": "У вибране ★", "ms": "Semat ke Kegemaran ★",
            "es": "Fijar en favoritos ★", "fr": "Épingler aux favoris ★", "pt": "Fixar nos favoritos ★", "ja": "お気に入りに登録 ★", "de": "Zu Favoriten ★"
        ],
        "VPN On": [
            "zh": "VPN 已连接", "zh-Hant": "VPN 已連線", "id": "VPN Aktif", "ru": "VPN вкл",
            "tr": "VPN Açık", "ko": "VPN 켜짐", "vi": "VPN Bật", "th": "VPN เปิดอยู่",
            "hi": "VPN चालू", "uk": "VPN увімк.", "ms": "VPN Hidup",
            "es": "VPN activa", "fr": "VPN actif", "pt": "VPN ativa", "ja": "VPNオン", "de": "VPN an"
        ],
        "No VPN": [
            "zh": "无 VPN", "zh-Hant": "無 VPN", "id": "Tanpa VPN", "ru": "Без VPN",
            "tr": "VPN Yok", "ko": "VPN 없음", "vi": "Không VPN", "th": "ไม่มี VPN",
            "hi": "VPN नहीं", "uk": "Без VPN", "ms": "Tiada VPN",
            "es": "Sin VPN", "fr": "Sans VPN", "pt": "Sem VPN", "ja": "VPNなし", "de": "Kein VPN"
        ],
        "Offline": [
            "zh": "离线", "zh-Hant": "離線", "id": "Offline", "ru": "Офлайн",
            "tr": "Çevrimdışı", "ko": "오프라인", "vi": "Ngoại tuyến", "th": "ออฟไลน์",
            "hi": "ऑफ़लाइन", "uk": "Офлайн", "ms": "Luar Talian",
            "es": "Sin conexión", "fr": "Hors ligne", "pt": "Sem internet", "ja": "オフライン", "de": "Offline"
        ],
        "Check": [
            "zh": "检测", "zh-Hant": "檢測", "id": "Periksa", "ru": "Проверить",
            "tr": "Kontrol", "ko": "확인", "vi": "Kiểm tra", "th": "ตรวจ",
            "hi": "जांचें", "uk": "Перевірити", "ms": "Semak",
            "es": "Comprobar", "fr": "Vérifier", "pt": "Verificar", "ja": "確認", "de": "Prüfen"
        ],
        "Share Link": [
            "zh": "分享链接", "zh-Hant": "分享連結", "id": "Bagikan Tautan", "ru": "Поделиться ссылкой",
            "tr": "Bağlantıyı Paylaş", "ko": "링크 공유", "vi": "Chia sẻ liên kết", "th": "แชร์ลิงก์",
            "hi": "लिंक साझा करें", "uk": "Поділитися посиланням", "ms": "Kongsi Pautan",
            "es": "Compartir enlace", "fr": "Partager le lien", "pt": "Compartilhar link", "ja": "リンクを共有", "de": "Link teilen"
        ],
        "Reset Preferences": [
            "zh": "重置偏好设置", "zh-Hant": "重設偏好設定", "id": "Reset Preferensi", "ru": "Сбросить настройки",
            "tr": "Tercihleri Sıfırla", "ko": "환경설정 초기화", "vi": "Đặt lại tùy chọn", "th": "รีเซ็ตการตั้งค่า",
            "hi": "प्राथमिकताएं रीसेट करें", "uk": "Скинути налаштування", "ms": "Tetap Semula Tetapan",
            "es": "Restablecer preferencias", "fr": "Réinitialiser les préférences", "pt": "Redefinir preferências", "ja": "設定をリセット", "de": "Einstellungen zurücksetzen"
        ]
    ]
}

private final class NetworkMonitor: ObservableObject {
    @Published var isConnected: Bool = true
    @Published var isVPNActive: Bool = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "unlockstore.network.monitor")

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            let vpn = path.availableInterfaces.contains { iface in
                let n = iface.name.lowercased()
                return n.hasPrefix("utun") || n.hasPrefix("ppp") || n.hasPrefix("ipsec")
            }
            DispatchQueue.main.async {
                self?.isConnected = connected
                self?.isVPNActive = vpn
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}



