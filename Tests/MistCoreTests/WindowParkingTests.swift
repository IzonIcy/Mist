import Foundation
import CoreGraphics
import Testing
@testable import MistCore

@Suite("Window parking")
struct WindowParkingTests {
    private let display = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test func parkedFramesLandBelowTheDisplay() {
        let frame = WindowParking.frame(for: CGRect(x: 40, y: 40, width: 600, height: 400), on: display)
        #expect(frame.minY >= display.maxY)
        #expect(WindowParking.isParked(frame, on: display))
    }

    @Test func parkingKeepsTheWindowSize() {
        let frame = WindowParking.frame(for: CGRect(x: 40, y: 40, width: 600, height: 400), on: display)
        #expect(frame.width == 600)
        #expect(frame.height == 400)
    }

    @Test func aWindowOnScreenIsNotParked() {
        #expect(WindowParking.isParked(CGRect(x: 40, y: 40, width: 600, height: 400), on: display) == false)
    }

    @Test func aDisplayBelowTheOriginStillParksBelow() {
        let stacked = CGRect(x: 0, y: 982, width: 1512, height: 982)
        let frame = WindowParking.frame(for: CGRect(x: 0, y: 0, width: 300, height: 200), on: stacked)
        #expect(frame.minY > stacked.maxY)
        #expect(WindowParking.isParked(frame, on: stacked))
    }

    @Test func degenerateSizesStayPositive() {
        let frame = WindowParking.frame(for: .zero, on: display)
        #expect(frame.width >= 1 && frame.height >= 1)
    }
}
