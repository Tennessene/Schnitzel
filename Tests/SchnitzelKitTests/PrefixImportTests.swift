//
//  PrefixImportTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct PrefixImportTests {
    let fileManager = FileManager.default

    func write(_ text: String, _ url: URL) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func link(_ url: URL, _ target: String) throws {
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(atPath: url.path, withDestinationPath: target)
    }

    func makePrefix(_ prefix: URL, user: String, build: String = "19045", arch: String = "win64") throws {
        try write("""
            WINE REGISTRY Version 2

            #arch=\(arch)

            [Software\\\\Microsoft\\\\Windows NT\\\\CurrentVersion] 1700000000
            #time=1da
            "CurrentBuildNumber"="\(build)"

            [Software\\\\Other] 1700000000
            "CurrentBuildNumber"="1"
            """, prefix.appending(path: "system.reg"))
        try write("""
            WINE REGISTRY Version 2

            [Software\\\\Wine\\\\DllOverrides] 1700000000
            "*d3d11"="native"
            "d3d9"="native,builtin"
            "quartz"="native, builtin"

            [Software\\\\Wine\\\\Mac Driver] 1700000000
            "RetinaMode"="Y"

            [Software\\\\Game] 1700000000
            "d3d9"="keep"
            """, prefix.appending(path: "user.reg"))
        try write("old", prefix.appending(path: ".update-timestamp"))
        try write("save", prefix.appending(path: "drive_c/users/\(user)/AppData/save.txt"))
        try write("x", prefix.appending(path: "drive_c/users/Public/x.txt"))
        try write("exe", prefix.appending(path: "drive_c/Games/Game/game.exe"))
        try link(prefix.appending(path: "dosdevices/c:"), prefix.appending(path: "drive_c").path)
        try link(prefix.appending(path: "dosdevices/z:"), "/")
        try link(prefix.appending(path: "dosdevices/d:"), prefix.appending(path: "drive_c/Games").path)
        try link(prefix.appending(path: "dosdevices/com1"), "/dev/null")
    }

    func makeBottle(_ home: URL, _ name: String = "My Bottle", conf: String = "", arch: String = "win64") throws -> URL {
        let bottle = home.appending(path: "Library/Application Support/CrossOver/Bottles/\(name)")
        try makePrefix(bottle, user: "crossover", arch: arch)
        try write("[Bottle]\n\"WINEMSYNC\" = \"0\"\n[EnvironmentVariables]\n;; a comment\n\"WINEMSYNC\" = \"1\"\n\(conf)\n[Other]\n\"WINEESYNC\" = \"1\"\n",
                  bottle.appending(path: "cxbottle.conf"))
        return bottle
    }

    func makeWrapper(_ folder: URL, _ name: String = "Old Game", info: [String: Any]) throws -> URL {
        let app = folder.appending(path: "\(name).app")
        try makePrefix(app.appending(path: "Contents/SharedSupport/prefix"), user: "Wineskin", build: "7601")
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }

    /// Every file and link below `folder` with its contents, to see whether anything changed.
    func snapshot(_ folder: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for path in try fileManager.subpathsOfDirectory(atPath: folder.path) {
            let file = folder.appending(path: path).path
            result[path] = (try? fileManager.destinationOfSymbolicLink(atPath: file)).map { "-> \($0)" }
                ?? (try? String(contentsOfFile: file, encoding: .utf8)) ?? "folder"
        }
        return result
    }

    @Test func findsBottlesAndWrappersOnly() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let home = scratch.url.appending(path: "home"), applications = scratch.url.appending(path: "Applications")
        _ = try makeBottle(home)
        _ = try makeWrapper(home.appending(path: "Applications/Sikarugir"), info: [:])
        _ = try makeWrapper(applications, "Another", info: [:])
        try write("", applications.appending(path: "Plain.app/Contents/Info.plist"))
        try fileManager.createDirectory(at: home.appending(path: "Library/Application Support/CrossOver/Bottles/empty"), withIntermediateDirectories: true)
        let found = ImportSource.find(home: home, applications: applications)
        #expect(found.map(\.name) == ["Another", "My Bottle", "Old Game"] && found.map(\.kind) == [.wrapper, .bottle, .wrapper])
        #expect(ImportSource.inspect(home) == nil)
    }

    @Test func readsABottlesSettings() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let source = try #require(ImportSource.inspect(try makeBottle(scratch.url, conf: "\"CX_GRAPHICS_BACKEND\" = \"dxvk\"")))
        let found = try source.settings()
        #expect(found.windowsVersion == .win10 && found.sync == .msync && found.highResolutionMode && found.program == nil)
        #expect(found.notes.count == 1 && found.notes[0].contains("DXVK"))
        let old = try #require(ImportSource.inspect(try makeBottle(scratch.url, "Old", arch: "win32")))
        #expect(throws: ImportError.only32Bit("Old")) { try old.settings() }
    }

    @Test func readsAWrappersSettings() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let app = try makeWrapper(scratch.url, info: ["Program Name and Path": "/Games/Game/game.exe", "Program Flags": "-windowed",
                                                      "WINEESYNC": 1, "WINEMSYNC": 0, "D3DMETAL": 1, "CLI Custom Commands": "export A=1"])
        let found = try #require(ImportSource.inspect(app)).settings()
        #expect(found.windowsVersion == .win7 && found.sync == .esync && found.notes == ["Its custom commands aren't taken over."])
        #expect(found.program == #"C:\Games\Game\game.exe"# && found.programOptions == "-windowed")
        var settings = PfanneSettings(name: "P")
        PrefixImport.apply(found, name: "Old Game", to: &settings)
        #expect(settings.programList.added == [.init(path: #"C:\Games\Game\game.exe"#, name: "Old Game")])
        #expect(settings.effectivePrograms["game.exe"]?.commandLineAppend == "-windowed" && settings.graphics.layer == .auto)
        #expect(ImportSource.windowsPath(ofWrapperProgram: "nothing.exe") == nil && ImportSource.windowsPath(ofWrapperProgram: "") == nil)
        #expect(ImportSource.windowsPath(ofWrapperProgram: #"D:\a.exe"#) == #"D:\a.exe"#)
    }

    @Test func theCopyIsCompleteAndSeparate() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let bottle = try makeBottle(scratch.url), outside = scratch.url.appending(path: "outside")
        try write("mine", outside.appending(path: "document.txt"))
        let user = bottle.appending(path: "drive_c/users/crossover")
        try link(user.appending(path: "Documents"), outside.path)
        try link(user.appending(path: "ToGames"), bottle.appending(path: "drive_c/Games").path) // into the original
        try link(user.appending(path: "Near"), "AppData")
        try link(user.appending(path: "Far"), "../../../../../../../../outside") // relative, and out of it
        try #require(fileManager.fileExists(atPath: user.appending(path: "Far/document.txt").path))
        let before = try snapshot(scratch.url.appending(path: "Library"))

        let prefix = scratch.url.appending(path: "Pfannen/New/prefix"), driveC = prefix.appending(path: "drive_c")
        try PrefixImport.copy(try #require(ImportSource.inspect(bottle)), to: prefix)

        func target(_ path: String) throws -> String { try fileManager.destinationOfSymbolicLink(atPath: prefix.appending(path: path).path) }
        #expect(try target("dosdevices/c:") == "../drive_c" && target("dosdevices/z:") == "/")
        #expect(try target("dosdevices/d:") == driveC.appending(path: "Games").path)
        #expect(!fileManager.fileExists(atPath: prefix.appending(path: "dosdevices/com1").path))
        #expect(try target("drive_c/users/crossover") == "schnitzel")
        #expect(try String(contentsOf: driveC.appending(path: "users/schnitzel/AppData/save.txt"), encoding: .utf8) == "save")
        #expect(try target("drive_c/users/schnitzel/ToGames") == driveC.appending(path: "Games").path)
        #expect(try target("drive_c/users/schnitzel/Near") == "AppData" && target("drive_c/users/schnitzel/Documents") == outside.path)
        #expect(fileManager.fileExists(atPath: driveC.appending(path: "users/schnitzel/Far/document.txt").path))
        #expect(!fileManager.fileExists(atPath: prefix.appending(path: ".update-timestamp").path))
        #expect(!fileManager.fileExists(atPath: prefix.appending(path: "cxbottle.conf").path))
        let registry = try String(contentsOf: prefix.appending(path: "user.reg"), encoding: .utf8)
        #expect(!registry.contains("native\"\n\"d3d9") && !registry.contains("*d3d11") && registry.contains("quartz") && registry.contains("\"d3d9\"=\"keep\""))

        // Changes in the copy never reach the original.
        for file in ["users/schnitzel/ToGames/Game/game.exe", "users/crossover/AppData/save.txt"] { try write("changed", driveC.appending(path: file)) }
        #expect(try snapshot(scratch.url.appending(path: "Library")) == before)
    }

    @Test func nothingIsCopiedWhileSomethingRunsInIt() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let bottle = try makeBottle(scratch.url)
        var info = stat()
        #expect(stat(bottle.path, &info) == 0)
        let locks = scratch.url.appending(path: "locks")
        let lock = locks.appending(path: "server-\(String(info.st_dev, radix: 16))-\(String(info.st_ino, radix: 16))/lock")
        try write("", lock)
        #expect(!ImportSource.isInUse(bottle, locks: locks.path))
        // A process doesn't see its own lock, so another one holds it.
        let holder = Process(), output = Pipe()
        holder.executableURL = URL(filePath: "/usr/bin/perl")
        holder.arguments = ["-e", "use Fcntl; open(F, '+<', $ARGV[0]) or die; my $l = pack('q q l s s', 0, 1, 0, F_WRLCK, 0); fcntl(F, F_SETLK, $l) or die; $| = 1; print 1; sleep 20", lock.path]
        holder.standardOutput = output
        try holder.run()
        defer { holder.terminate() }
        _ = try output.fileHandleForReading.read(upToCount: 1)
        #expect(ImportSource.isInUse(bottle, locks: locks.path))
    }
}
