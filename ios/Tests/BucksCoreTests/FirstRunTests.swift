import Foundation
import Testing
@testable import BucksCore

/// First-run guidance: the pure rules. Same cases as Android's FirstRunTest.
struct FirstRunTests {
    private let day = FirstRun.dayS
    private var now: TimeInterval { 100 * day }

    @Test func locationExplainerComesBackEveryThreeDays() {
        #expect(FirstRun.locationDue(lastAsked: 0, now: now))
        #expect(!FirstRun.locationDue(lastAsked: now - 2 * day, now: now))
        #expect(FirstRun.locationDue(lastAsked: now - 3 * day, now: now))
    }

    @Test func nudgeWaitsForTheSecondLaunchAndAWeek() {
        #expect(!FirstRun.nudgeDue(launches: 1, lastShown: 0, dismissals: 0, now: now, hasPageOrVehicle: false))
        #expect(FirstRun.nudgeDue(launches: 2, lastShown: 0, dismissals: 0, now: now, hasPageOrVehicle: false))
        #expect(!FirstRun.nudgeDue(launches: 5, lastShown: now - 6 * day, dismissals: 0, now: now, hasPageOrVehicle: false))
        #expect(FirstRun.nudgeDue(launches: 5, lastShown: now - 7 * day, dismissals: 0, now: now, hasPageOrVehicle: false))
    }

    @Test func nudgeStopsAfterThreeDismissalsOrOnceThereIsAPageOrVehicle() {
        #expect(!FirstRun.nudgeDue(launches: 9, lastShown: 0, dismissals: 3, now: now, hasPageOrVehicle: false))
        #expect(FirstRun.nudgeDue(launches: 9, lastShown: 0, dismissals: 2, now: now, hasPageOrVehicle: false))
        #expect(!FirstRun.nudgeDue(launches: 9, lastShown: 0, dismissals: 0, now: now, hasPageOrVehicle: true))
    }

    @Test func oneLaunchPromptInPriorityOrder() {
        #expect(FirstRun.launchPick(update: true, location: true, notifications: true) == .update)
        #expect(FirstRun.launchPick(update: false, location: true, notifications: true) == .location)
        #expect(FirstRun.launchPick(update: false, location: false, notifications: true) == .notifications)
        #expect(FirstRun.launchPick(update: false, location: false, notifications: false) == FirstRun.Prompt.none)
    }

    @Test func homeShowsTheTourOnTheFirstVisitWhateverTheLaunchPrompt() {
        #expect(FirstRun.homePick(launch: .location, tourSeen: false, nudgeDue: false) == .tour)
        #expect(FirstRun.homePick(launch: FirstRun.Prompt.none, tourSeen: false, nudgeDue: true) == .tour)
    }

    @Test func theNudgeWaitsForALaunchWithNoOtherPrompt() {
        #expect(FirstRun.homePick(launch: FirstRun.Prompt.none, tourSeen: true, nudgeDue: true) == .nudge)
        #expect(FirstRun.homePick(launch: .notifications, tourSeen: true, nudgeDue: true) == FirstRun.Prompt.none)
        #expect(FirstRun.homePick(launch: FirstRun.Prompt.none, tourSeen: true, nudgeDue: false) == FirstRun.Prompt.none)
    }

    @Test func storeLookupOnlyReportsANewerVersion() {
        let answer = Data(#"{"resultCount":1,"results":[{"version":"1.4.0"}]}"#.utf8)
        #expect(FirstRun.newerStoreVersion(answer, current: "1.3.9") == "1.4.0")
        #expect(FirstRun.newerStoreVersion(answer, current: "1.4.0") == nil)
        #expect(FirstRun.newerStoreVersion(Data(#"{"resultCount":0,"results":[]}"#.utf8), current: "1.0.0") == nil)
        #expect(FirstRun.newerStoreVersion(Data("not json".utf8), current: "1.0.0") == nil)
    }
}
