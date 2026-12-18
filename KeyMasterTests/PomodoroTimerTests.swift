import XCTest
@testable import KeyMaster

@MainActor
final class PomodoroTimerTests: XCTestCase {
    func testSkipDoesNotIncrementCompletedFocusCount() {
        let timer = PomodoroTimer(
            configuration: PomodoroConfiguration(
                focusDuration: 1500,
                shortBreakDuration: 300,
                longBreakDuration: 900,
                focusSessionsBeforeLongBreak: 2
            )
        )

        XCTAssertEqual(timer.mode, .idle)
        XCTAssertEqual(timer.statusItemSystemImage, "timer")

        timer.startFocus()
        XCTAssertEqual(timer.mode, .running)
        XCTAssertEqual(timer.phase, .focus)

        timer.skip()
        XCTAssertEqual(timer.phase, .shortBreak)
        XCTAssertEqual(timer.completedFocusCount, 0)
        XCTAssertEqual(timer.statusItemSystemImage, "cup.and.saucer.fill")

        timer.skip()
        XCTAssertEqual(timer.mode, .idle)
        XCTAssertNil(timer.phase)
        XCTAssertEqual(timer.statusItemSystemImage, "timer")
        timer.stop()
    }

    func testPauseAndResumePreserveRemainingTime() {
        let timer = PomodoroTimer(
            configuration: PomodoroConfiguration(
                focusDuration: 600,
                shortBreakDuration: 120,
                longBreakDuration: 300,
                focusSessionsBeforeLongBreak: 4
            )
        )

        timer.startFocus()
        timer.pause()
        XCTAssertEqual(timer.mode, .paused)
        XCTAssertEqual(timer.statusItemSystemImage, "pause.circle")
        let pausedRemaining = timer.remainingSeconds
        XCTAssertGreaterThan(pausedRemaining, 0)
        XCTAssertLessThanOrEqual(pausedRemaining, 600)

        timer.resume()
        XCTAssertEqual(timer.mode, .running)
        XCTAssertLessThanOrEqual(timer.remainingSeconds, pausedRemaining)
        timer.stop()
    }
}
