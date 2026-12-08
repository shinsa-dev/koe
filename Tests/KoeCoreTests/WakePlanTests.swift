import Foundation
import KoeCore
import Testing

struct WakePlanTests {
    private func route(_ chosen: ModelID, loaded: Bool = true) -> TranscriberRoute {
        TranscriberRoute.resolve(chosen: chosen, install: .installed, canRun: true, loadError: nil, isLoaded: loaded)
    }

    private var ready: TranscriberRoute { route(.fluidSpeechPro) }

    private func plan(enabled: Bool = true, session: Bool = false, microphone: PermissionStatus = .granted,
                      bluetooth: Bool = false, route: TranscriberRoute? = nil) -> WakePlan {
        WakePlan.decide(enabled: enabled, sessionOpen: session, microphone: microphone, bluetooth: bluetooth,
                        route: route ?? ready)
    }

    @Test func listensWhenEverythingIsReady() {
        #expect(plan() == .listening)
        #expect(plan().isListening)
        #expect(plan().reason == nil)
    }

    @Test func eachReasonNotToListen() {
        #expect(plan(enabled: false) == .off)
        #expect(plan(enabled: false).reason == nil)
        #expect(plan(session: true) == .session)
        #expect(plan(microphone: .denied) == .microphone)
        #expect(plan(microphone: .notDetermined) == .microphone)
        #expect(plan(bluetooth: true) == .bluetooth)
        #expect(plan(route: route(.fluidSpeechPro, loaded: false)) == .model(.fluidSpeechPro))
        #expect(plan(route: route(.apple)) == .model(.apple))
        #expect(plan(route: route(.whisperTurbo)) == .model(.whisperTurbo))
        for reason in [WakePlan.session, .microphone, .bluetooth, .model(.apple), .model(.parakeetV3)] {
            #expect(reason.reason?.isEmpty == false)
            #expect(!reason.isListening)
        }
    }

    @Test func theSwitchAndThePermissionComeFirst() {
        #expect(plan(enabled: false, session: true, microphone: .denied, bluetooth: true) == .off)
        #expect(plan(session: true, microphone: .denied, bluetooth: true) == .microphone)
        #expect(plan(session: true, bluetooth: true) == .bluetooth)
    }

    @Test func aModelStillLoadingSaysWhichOne() {
        let reason = WakePlan.model(.fluidSpeechPro).reason ?? ""
        #expect(reason.contains(TranscriptionModel.model(.fluidSpeechPro).name))
    }

    @Test func theSettingIsOffUntilTurnedOnAndRoundTrips() {
        #expect(KoeSettings().wakePhrase == false)
        var settings = KoeSettings()
        settings.wakePhrase = true
        #expect(KoeSettings(values: settings.values).wakePhrase)
    }
}

extension WakePlanTests {
    /// The standby ring the plan's listening fills.
    struct Ring {
        @Test func slicesByTime() {
            var ring = AudioRing(seconds: 1, rate: 10)
            ring.append((0..<5).map(Float.init), at: 2)
            #expect(ring.start == 2)
            #expect(ring.end == 2.5)
            #expect(ring.samples(from: 2.2) == [2, 3, 4])
            #expect(ring.samples(from: 2.1, to: 2.3) == [1, 2])
            #expect(ring.samples(from: 0) == [0, 1, 2, 3, 4])
            #expect(ring.samples(from: 9).isEmpty)
        }

        @Test func keepsOnlyTheNewestSeconds() {
            var ring = AudioRing(seconds: 1, rate: 10)
            ring.append((0..<25).map(Float.init), at: 0)
            #expect(ring.start == 1.5)
            #expect(ring.samples(from: 0) == (15..<25).map(Float.init))
            #expect(ring.samples(from: 2.2) == [22, 23, 24])
        }

        @Test func aJumpInTimeStartsAgain() {
            var ring = AudioRing(seconds: 1, rate: 10)
            ring.append([1, 2, 3], at: 0)
            ring.append([4, 5], at: 0.3)
            #expect(ring.samples(from: 0) == [1, 2, 3, 4, 5])
            ring.append([9], at: 7)
            #expect(ring.start == 7)
            #expect(ring.samples(from: 0) == [9])
            ring.clear()
            #expect(ring.samples(from: 0).isEmpty)
        }
    }
}
