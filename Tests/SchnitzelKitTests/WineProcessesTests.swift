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
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, ["/Engines/e/bin/wineserver", "wineserver", "WINEPREFIX=/P"])) == nil)
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, ["/bin/bash", "bash", "WINEPREFIX=/P"])) == nil)
        #expect(WineProcess.parse(pid: 7, Self.block(count: 1, [engine, "x.exe"])) == nil)
        #expect(WineProcess.parse(pid: 7, [1, 0]) == nil)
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
        #expect(activity.isActive)
        #expect(PfanneActivity(processes: [processes.last!], programs: programs, in: pfanne) == PfanneActivity())
    }

    @Test func ordinaryProcessesArentWine() {
        #expect(!WineProcess.all().contains { $0.pid == getpid() })
    }

    @Test func startingEndsWithAWindowOrAfterAWhile() {
        #expect(StartingRule.isOver(after: 1, hasProcess: true, hasWindow: true))
        #expect(!StartingRule.isOver(after: 45, hasProcess: true, hasWindow: false))
        #expect(StartingRule.isOver(after: 61, hasProcess: true, hasWindow: false))
        #expect(!StartingRule.isOver(after: 120, hasProcess: false, hasWindow: false))
        #expect(StartingRule.isOver(after: 181, hasProcess: false, hasWindow: false))
    }
}
