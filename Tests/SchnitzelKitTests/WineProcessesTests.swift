//
//  WineProcessesTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation
import Testing
@testable import SchnitzelKit

@Suite struct WineProcessesTests {
    static func block(count: Int32, _ fields: [String]) -> [UInt8] {
        withUnsafeBytes(of: count.littleEndian) { Array($0) } + fields.flatMap { Array($0.utf8) + [0, 0] }
    }

    @Test func readsTheProgramAndPfanneOfAProcess() {
        let engine = "/Engines/e/lib/wine/x86_64-unix/wine"
        let process = WineProcess.parse(pid: 7, Self.block(count: 3, [engine, #"C:\windows\system32\svchost.exe"#, "-k", "LANG=en", "WINEPREFIX=/P/My Pfanne/prefix", "X=1"]))
        #expect(process == WineProcess(pid: 7, prefix: "/P/My Pfanne/prefix", program: #"C:\windows\system32\svchost.exe"#))
        // Wine's renamed processes report one argument whatever they started with.
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, [engine, "/P/x.exe ", "WINEPREFIX=/P"]))?.program == "/P/x.exe")
        // Started through a link with the program's name.
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, ["/var/folders/x/T/winetemp-1-2-3-4/steam", #"C:\Steam\steam.exe"#, "WINEPREFIX=/P"]))?.program == #"C:\Steam\steam.exe"#)
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, ["/Engines/e/bin/wineserver", "wineserver", "WINEPREFIX=/P"])) == nil)
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, ["/bin/bash", "bash", "WINEPREFIX=/P"])) == nil)
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, [engine, "x.exe"])) == nil)
        #expect(WineProcess.parse(pid: 7, [1, 0]) == nil)
    }

    @Test func keepsWhatJoiningTheRunningProgramsNeeds() {
        let process = WineProcess.parse(pid: 7, Self.block(count: 1, ["/E/bin/wine", #"C:\a.exe"#, "WINEMSYNC=1", "WINEPREFIX=/P", "WINEDLLPATH=/E/lib/wine", "WINEDEBUG=x", "HOME=/h"]))
        #expect(process?.prefix == "/P")
        #expect(process?.environment == ["WINEMSYNC": "1", "WINEDLLPATH": "/E/lib/wine"])
    }

    @Test func noticesAnotherSyncMethod() {
        var settings = PfanneSettings(name: "Test")
        func matches(_ environment: [String: String]) -> Bool {
            WineProcess(pid: 1, prefix: "/P", program: "a.exe", environment: environment).usesSync(of: settings)
        }
        settings.wine.enhancedSync = .msync
        #expect(matches(["WINEMSYNC": "1", "WINEESYNC": "1"]))
        #expect(!matches([:]))
        settings.wine.enhancedSync = .none
        #expect(matches([:]))
        #expect(matches(["WINEMSYNC": "0", "WINEESYNC": "0"]))
        #expect(!matches(["WINEMSYNC": "1", "WINEESYNC": "1"]))
    }

    @Test func findsTheToolThatRunsAnInstallerPackage() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try ProgramScannerTests().makePfanne(scratch)
        let prefix = pfanne.prefixURL.path
        let processes = [WineProcess(pid: 1, prefix: prefix, program: #"C:\windows\system32\msiexec.exe"#),
                         WineProcess(pid: 2, prefix: prefix, program: "/Users/me/Downloads/Setup.exe"),
                         WineProcess(pid: 3, prefix: "/other", program: #"C:\windows\system32\msiexec.exe"#)]
        func pids(_ name: String) -> Set<Int32> { ProgramControl.pids(other: name, among: [], processes: processes, in: pfanne) }
        #expect(pids("Game.msi") == [1])
        #expect(pids("Setup.exe") == [2])
        #expect(pids("run.bat").isEmpty)
        #expect(pids("Gone.exe").isEmpty)
    }

    @Test func assignsProcessesToTheClosestProgram() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try ProgramScannerTests().makePfanne(scratch)
        let programs = ProgramScanner.programs(in: pfanne)
        let prefix = pfanne.prefixURL.path
        let steam = #"C:\Program Files (x86)\Steam"#
        let files = [
            steam + #"\steam.exe"#, steam + #"\bin\cef\steamwebhelper.exe"#, steam + #"\steamservice.exe"#,
            steam + #"\steamapps\common\Grand Theft Auto V\GTA5.exe"#,
            #"C:\Program Files\Rockstar Games\Launcher\RockstarService.exe"#,
            #"C:\Program Files\Rockstar Games\Social Club\SocialClubHelper.exe"#,
            #"C:\windows\system32\explorer.exe"#, "/Users/me/Downloads/Setup.exe"
        ]
        let processes = files.enumerated().map { WineProcess(pid: Int32($0.offset), prefix: prefix, program: $0.element) }
            + [WineProcess(pid: 99, prefix: "/other/prefix", program: steam + #"\steam.exe"#)]
        let activity = PfanneActivity(processes: processes, programs: programs, in: pfanne)
        #expect(activity.programs[#"path:c:\program files (x86)\steam\steam.exe"#] == [0, 1])
        #expect(activity.programs["steam:271590"] == [3])
        // Its background service doesn't make the launcher count as open.
        #expect(activity.programs.keys.count == 2)
        #expect(activity.others == ["Setup.exe"])
        #expect(activity.otherPrograms == ["Setup.exe": [7]])
        #expect(activity.isActive)
        #expect(PfanneActivity(processes: [processes.last!], programs: programs, in: pfanne) == PfanneActivity())
    }

    @Test func ordinaryProcessesArentWine() {
        #expect(!WineProcess.all().contains { $0.pid == getpid() })
    }

    @Test func recognizesGamesOnOtherDrives() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "Test", engine: nil)
        let disk = try scratch.tree("disk", ["common/Portal 2/portal2.exe": "x", "common/Portal 2/bin/other.exe": "x"])
        let devices = pfanne.prefixURL.appending(path: "dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: devices.appending(path: "d:"), withDestinationURL: disk)
        let folder = disk.appending(path: "common/Portal 2")
        let game = InstalledProgram(id: "steam:620", name: "Portal 2", launch: .steam(appID: 620, steam: disk),
                                    executable: folder.appending(path: "portal2.exe"), folder: folder, isLauncher: false)
        let process = WineProcess(pid: 1, prefix: pfanne.prefixURL.path, program: #"D:\common\Portal 2\bin\other.exe"#)
        let activity = PfanneActivity(processes: [process], programs: [game], in: pfanne)
        #expect(activity.programs["steam:620"] == [1])
        #expect(activity.others.isEmpty)
    }

    @Test func knowsWhenOnlyWindowsOwnProcessesAreLeft() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "Test", engine: nil)
        func activity(_ program: String) -> PfanneActivity {
            PfanneActivity(processes: [WineProcess(pid: 1, prefix: pfanne.prefixURL.path, program: program)], programs: [], in: pfanne)
        }
        #expect(activity(#"C:\windows\system32\services.exe"#).isActive)
        #expect(!activity(#"C:\windows\system32\services.exe"#).hasPrograms)
        #expect(!activity("start.exe").hasPrograms)
        #expect(activity("start.exe").others.isEmpty)
        #expect(activity(#"C:\windows\notepad.exe"#).hasPrograms)
        #expect(activity(#"C:\Game\services.exe"#).hasPrograms)
    }

    @Test func startingEndsWithAWindowOrAfterAWhile() {
        let start = Date(timeIntervalSince1970: 0)
        let known = InstalledProgram(id: "a", name: "A", launch: .file(start: "/a.exe"), executable: URL(filePath: "/a.exe"), isLauncher: false)

        var program = StartingProgram(known, since: start)
        func ends(hasProcess: Bool, hasWindow: Bool, at seconds: TimeInterval) -> Bool {
            program.update(hasProcess: hasProcess, hasWindow: hasWindow, now: start.addingTimeInterval(seconds))
        }
        #expect(!ends(hasProcess: false, hasWindow: false, at: 120))
        // The 60 seconds count from when its process appeared.
        #expect(!ends(hasProcess: true, hasWindow: false, at: 130))
        #expect(!ends(hasProcess: true, hasWindow: false, at: 185))
        // A launcher that restarts itself is gone for a moment.
        #expect(!ends(hasProcess: false, hasWindow: false, at: 188))
        #expect(ends(hasProcess: true, hasWindow: true, at: 189))

        program = StartingProgram(known, since: start)
        #expect(!ends(hasProcess: true, hasWindow: false, at: 2))
        #expect(ends(hasProcess: false, hasWindow: false, at: 13))
        program = StartingProgram(known, since: start)
        #expect(ends(hasProcess: false, hasWindow: false, at: 181))
        program = StartingProgram(InstalledProgram(id: "b", name: "B", launch: .file(start: "/b.lnk"), isLauncher: false), since: start)
        #expect(ends(hasProcess: false, hasWindow: false, at: 21))
    }
}

private extension InstalledProgram.Launch {
    static func file(start path: String) -> Self { .file(URL(filePath: path)) }
}
