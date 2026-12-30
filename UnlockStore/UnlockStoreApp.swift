//
//  lara.swift
//  UnlockStore
//

import SwiftUI
import Darwin

var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false
var gAutorunMode: Bool = false

@main
struct UnlockStoreApp: App {
    @StateObject private var mgr = UnlockStoreManager.shared
    @Environment(\.scenePhase) var scenephase

    init() {
        #if DEBUG
        weonadebugbuild_pjbweouttahereexclamationmark = true
        #endif

        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(mgr)
                .onAppear {
                    mgr.sceneIsActive = true
                    _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
                    offsets_init()
                    mgr.profileReady = lara_profile_ready()
                    init_offsets()
                    mgr.hasOffsets = emergencyfixfunctiontobereplacedlateronquestionmark()
                }
                .onChange(of: scenephase, perform: handleScenePhase)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                    print("[lifecycle] willTerminate")
                    fflush(stdout)
                    mgr.terminateForLifecycle()
                }
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .inactive:
            print("[lifecycle] scene inactive: suspending RemoteCall/carrier")
            fflush(stdout)
            handlebg("inactive")

        case .background:
            print("[lifecycle] scene background")
            fflush(stdout)
            handlebg("background")
            globallogger.stopcapture()

        case .active:
            print("[lifecycle] scene active")
            fflush(stdout)
            globallogger.capture()
            mgr.handleSceneBecameActive()

        @unknown default:
            break
        }
    }

    private func handlebg(_ reason: String) {
        print("[lifecycle] handlebg start reason=\(reason) dsrunning=\(mgr.dsrunning) dsready=\(mgr.dsready) rcready=\(mgr.rcready) inFlight=\(mgr.lifecycleTeardownInFlight)")
        fflush(stdout)
        var bgTask = UIBackgroundTaskIdentifier.invalid
        bgTask = UIApplication.shared.beginBackgroundTask(
            withName: "unlockstore-lifecycle-suspend", expirationHandler: {
                if bgTask != .invalid {
                    UIApplication.shared.endBackgroundTask(bgTask)
                    bgTask = .invalid
                }
            })
        mgr.suspendForBackground {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        print("[lifecycle] handlebg returned")
        fflush(stdout)
    }
}

extension String: @retroactive Error {}
