import Foundation
import XCTest
@testable import KeyMaster

final class AppUpdaterTests: XCTestCase {
    func testSemVerComparisonHandlesStandardAndPrereleaseVersions() {
        XCTAssertTrue(AppUpdater.isNewerVersion(current: "0.1.4", candidate: "0.2.0"))
        XCTAssertTrue(AppUpdater.isNewerVersion(current: "0.1.4", candidate: "v0.2.0"))
        XCTAssertTrue(AppUpdater.isNewerVersion(current: "0.2.0-beta.1", candidate: "0.2.0"))
        XCTAssertFalse(AppUpdater.isNewerVersion(current: "0.2.0", candidate: "0.2.0"))
        XCTAssertFalse(AppUpdater.isNewerVersion(current: "0.2.0", candidate: "0.1.9"))
        XCTAssertFalse(AppUpdater.isNewerVersion(current: "0.2.0", candidate: "0.2.0-rc.1"))
        XCTAssertFalse(AppUpdater.isNewerVersion(current: "invalid", candidate: "0.2.0"))
    }

    func testDownloadURLAllowlistRejectsUntrustedHosts() throws {
        let trusted1 = try XCTUnwrap(URL(string: "https://github.com/iteron-me/KeyMaster/releases/download/v0.2.0/KeyMaster-0.2.0-macos-universal.dmg"))
        let trusted2 = try XCTUnwrap(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/123"))
        let trusted3 = try XCTUnwrap(URL(string: "https://release-assets.githubusercontent.com/file"))
        let untrusted = try XCTUnwrap(URL(string: "https://evil.example.com/KeyMaster-0.2.0-macos-universal.dmg"))
        let otherRepo = try XCTUnwrap(URL(string: "https://github.com/other/KeyMaster/releases/download/v0.2.0/KeyMaster.dmg"))

        XCTAssertTrue(AppUpdater.isAllowedDownloadURL(trusted1))
        XCTAssertTrue(AppUpdater.isAllowedDownloadURL(trusted2))
        XCTAssertTrue(AppUpdater.isAllowedDownloadURL(trusted3))
        XCTAssertFalse(AppUpdater.isAllowedDownloadURL(untrusted))
        XCTAssertFalse(AppUpdater.isAllowedDownloadURL(otherRepo))
    }

    func testExtractTagFromReleaseURL() throws {
        let url = try XCTUnwrap(URL(string: "https://github.com/iteron-me/KeyMaster/releases/tag/v0.2.0"))
        XCTAssertEqual(AppUpdater.extractTag(fromReleaseURL: url), "v0.2.0")

        let trailingSlash = try XCTUnwrap(URL(string: "https://github.com/iteron-me/KeyMaster/releases/tag/v0.2.0/"))
        XCTAssertEqual(AppUpdater.extractTag(fromReleaseURL: trailingSlash), "v0.2.0")

        let invalid = try XCTUnwrap(URL(string: "https://github.com/iteron-me/KeyMaster/releases"))
        XCTAssertNil(AppUpdater.extractTag(fromReleaseURL: invalid))
    }

    func testSelectReleaseFromGitHubJSON() throws {
        let json = #"""
        {
          "tag_name": "v0.2.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "KeyMaster-0.2.0-macos-universal.dmg",
              "browser_download_url": "https://github.com/iteron-me/KeyMaster/releases/download/v0.2.0/KeyMaster-0.2.0-macos-universal.dmg"
            },
            {
              "name": "KeyMaster-0.2.0-macos-universal.dmg.sha256",
              "browser_download_url": "https://github.com/iteron-me/KeyMaster/releases/download/v0.2.0/KeyMaster-0.2.0-macos-universal.dmg.sha256"
            }
          ]
        }
        """#.data(using: .utf8)!

        let release = try XCTUnwrap(AppUpdater.selectRelease(fromGitHubJSON: json, currentVersion: "0.1.4"))
        XCTAssertEqual(release.tag, "v0.2.0")
        XCTAssertEqual(release.version, "0.2.0")
        XCTAssertEqual(release.assetName, "KeyMaster-0.2.0-macos-universal.dmg")
        XCTAssertNotNil(release.sha256URL)

        XCTAssertNil(try AppUpdater.selectRelease(fromGitHubJSON: json, currentVersion: "0.2.0"))
    }

    func testParseAndComputeSHA256() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("payload.bin")
        try Data("keymaster".utf8).write(to: fileURL)

        let digest = try AppUpdater.computeSHA256Hex(forFileAt: fileURL)
        XCTAssertEqual(digest.count, 64)
        XCTAssertEqual(AppUpdater.parseSHA256Hex(from: "\(digest)  KeyMaster-0.2.0-macos-universal.dmg\n"), digest)
        XCTAssertNil(AppUpdater.parseSHA256Hex(from: "not-a-sha256"))
    }

    func testSelectTargetBundleFallsBackFromTranslocatedOrMountedPaths() {
        let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let userApps = URL(fileURLWithPath: "/Users/test/Applications", isDirectory: true)

        let normalBundle = URL(fileURLWithPath: "/Applications/KeyMaster.app", isDirectory: true)
        XCTAssertEqual(
            AppUpdater.selectTargetAppBundleURL(
                currentBundleURL: normalBundle,
                systemApplicationsURL: systemApps,
                userApplicationsURL: userApps,
                directoryExists: { _ in true },
                isWritable: { _ in true }
            ),
            normalBundle
        )

        let translocated = URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/KeyMaster.app", isDirectory: true)
        XCTAssertEqual(
            AppUpdater.selectTargetAppBundleURL(
                currentBundleURL: translocated,
                systemApplicationsURL: systemApps,
                userApplicationsURL: userApps,
                directoryExists: { _ in false },
                isWritable: { $0 == systemApps }
            ),
            systemApps.appendingPathComponent("KeyMaster.app", isDirectory: true)
        )

        let mounted = URL(fileURLWithPath: "/Volumes/KeyMaster/KeyMaster.app", isDirectory: true)
        XCTAssertEqual(
            AppUpdater.selectTargetAppBundleURL(
                currentBundleURL: mounted,
                systemApplicationsURL: systemApps,
                userApplicationsURL: userApps,
                directoryExists: { _ in false },
                isWritable: { $0 == userApps }
            ),
            userApps.appendingPathComponent("KeyMaster.app", isDirectory: true)
        )
    }
}
