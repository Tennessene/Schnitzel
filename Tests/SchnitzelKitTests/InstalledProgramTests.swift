//
//  InstalledProgramTests.swift
//  SchnitzelKitTests
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//  See the LICENSE file in the repository root.
//

import Foundation
import Testing
@testable import SchnitzelKit

/// Builds shortcuts the way Windows installers write them.
enum ShortcutBuilder {
    static func make(target: String?, arguments: String? = nil, icon: String? = nil, description: String? = nil,
                     advertised: Bool = false, variableTarget: String? = nil) -> Data {
        var builder = PEBuilder()
        var flags: UInt32 = 0x1 | 0x80 // shell item list, Unicode
        if target != nil { flags |= 0x2 }
        if description != nil { flags |= 0x4 }
        if arguments != nil { flags |= 0x20 }
        if icon != nil { flags |= 0x40 }
        if advertised { flags |= 0x1000 }
        builder.u32(0x4C)
        builder.bytes.append(contentsOf: [0x01, 0x14, 0x02, 0, 0, 0, 0, 0, 0xC0, 0, 0, 0, 0, 0, 0, 0x46])
        builder.u32(flags)
        builder.bytes.append(Data(count: 0x4C - 24))
        builder.u16(6); builder.u32(0xAABBCCDD); builder.u16(0) // items, skipped by the reader
        if let target {
            let path = Array(target.utf8)
            let start = 0x1C
            builder.u32(UInt32(start + path.count + 2)) // size
            builder.u32(UInt32(start)); builder.u32(1)   // header size, has a local path
            builder.u32(0); builder.u32(UInt32(start))   // volume, local path
            builder.u32(0); builder.u32(UInt32(start + path.count + 1)) // network, suffix
            builder.bytes.append(contentsOf: path + [0, 0])
        }
        for text in [description, arguments, icon].compactMap({ $0 }) {
            builder.u16(UInt16(text.utf16.count))
            text.utf16.forEach { builder.u16($0) }
        }
        if let variableTarget {
            builder.u32(0x314); builder.u32(0xA000_0001)
            builder.bytes.append(Data(count: 260))
            variableTarget.utf16.forEach { builder.u16($0) }
            builder.bytes.append(Data(count: 520 - variableTarget.utf16.count * 2))
        }
        builder.u32(0)
        return builder.bytes
    }
}

@Suite struct WindowsShortcutTests {
    @Test func readsTargetArgumentsAndIcon() throws {
        let data = ShortcutBuilder.make(target: #"C:\Games\Über Game\game.exe"#, arguments: "-windowed", icon: #"C:\Games\game.ico"#, description: "A game")
        let shortcut = try #require(WindowsShortcut(data: data))
        #expect(shortcut.arguments == "-windowed")
        #expect(shortcut.iconLocation == #"C:\Games\game.ico"#)
        #expect(shortcut.target?.hasSuffix("game.exe") == true)
    }

    @Test func readsATargetWithVariables() throws {
        let data = ShortcutBuilder.make(target: nil, variableTarget: #"%ProgramFiles(x86)%\Game\game.exe"#)
        #expect(WindowsShortcut(data: data)?.target == #"C:\Program Files (x86)\Game\game.exe"#)
        #expect(WindowsShortcut.expanded(#"%Unknown%\game.exe"#) == nil)
    }

    @Test func survivesDamagedFiles() {
        let data = ShortcutBuilder.make(target: #"C:\Games\game.exe"#, arguments: "-a", icon: "i", variableTarget: "x")
        for length in 0..<data.count { _ = WindowsShortcut(data: data.prefix(length)) }
        for index in 20..<data.count {
            var damaged = data
            damaged[index] = 0xFF
            _ = WindowsShortcut(data: damaged)
        }
        #expect(WindowsShortcut(data: Data("not a shortcut".utf8)) == nil)
    }
}

@Suite struct SteamLibraryTests {
    static func manifest(_ id: Int, _ name: String, folder: String, flags: Int = 4, played: Int = 0) -> String {
        """
        "AppState"
        {
        \t"appid"\t\t"\(id)"
        \t"LauncherPath"\t\t"C:\\\\Program Files (x86)\\\\Steam\\\\steam.exe"
        \t"name"\t\t"\(name)"
        \t"StateFlags"\t\t"\(flags)"
        \t"installdir"\t\t"\(folder)"
        \t"LastPlayed"\t\t"\(played)"
        \t"InstalledDepots" { "1" { "manifest" "2" } }
        }
        """
    }

    @Test func readsValvesFormat() throws {
        let value = try #require(ValveText.parse(#""A" { "b" "c:\\d \"e\"" // note"# + "\n" + #"f g }"#))
        #expect(value["a"]?["B"]?.text == #"c:\d "e""#)
        #expect(value["a"]?["f"]?.text == "g")
        #expect(ValveText.parse(#""A" { "b" "c""#) == nil)
        #expect(ValveText.parse("}") == nil)
        #expect(ValveText.parse(String(repeating: "a { ", count: 100)) == nil)
    }

    @Test func skipsHelpersAndUnfinishedGames() {
        let library = URL(filePath: "/library")
        func name(_ id: Int, _ name: String, flags: Int = 4) -> String? {
            SteamLibrary.game(manifest: Self.manifest(id, name, folder: "Folder", flags: flags), library: library)?.name
        }
        #expect(name(271590, "Grand Theft Auto V Legacy") == "Grand Theft Auto V Legacy")
        #expect(name(1, "Update Wanted", flags: 6) == "Update Wanted")
        #expect(name(1, "Downloading", flags: 1026) == nil)
        #expect(name(228980, "Steamworks Common Redistributables") == nil)
        #expect(name(2, "Proton 9.0") == nil)
        #expect(name(3, "Proton Pulse") == "Proton Pulse")
        #expect(SteamLibrary.game(manifest: Self.manifest(4, "Bad", folder: ".."), library: library) == nil)
    }
}

@Suite struct ProgramScannerTests {
    let start = "ProgramData/Microsoft/Windows/Start Menu/Programs"
    let steam = "Program Files (x86)/Steam"

    /// A Pfanne with Steam, the Rockstar Games Launcher, GTA V, a program with two shortcuts and leftovers.
    func makePfanne(_ scratch: Scratch) throws -> Pfanne {
        let pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "Test", engine: nil)
        let games = "\(steam)/steamapps/common/Grand Theft Auto V"
        for file in ["\(steam)/steam.exe", "Program Files/Rockstar Games/Launcher/LauncherPatcher.exe",
                     "Program Files/Editor/editor.exe", "Program Files/Editor/unins000.exe", "windows/notepad.exe",
                     "\(games)/GTA5_BE.exe", "\(games)/PlayGTAV.exe", "\(games)/redist/vc_redist.exe", "Tools/tool.exe"] {
            try write(Data("x".utf8), file, pfanne)
        }
        try write(Data(count: 5000), "\(games)/GTA5.exe", pfanne)
        try write(Data(count: 9000), "\(games)/x64/bigger.exe", pfanne)

        try link(#"C:\Program Files (x86)\Steam\steam.exe"#, "\(start)/Steam/Steam.lnk", pfanne)
        try link(#"C:\Program Files (x86)\Steam\steam.exe"#, "users/Public/Desktop/Steam.lnk", pfanne)
        // Rockstar's installer really writes the double backslash.
        try link(#"C:\Program Files\Rockstar Games\Launcher\\LauncherPatcher.exe"#, "users/crossover/Desktop/Rockstar Games Launcher.lnk", pfanne)
        try link(#"C:\Program Files\Editor\editor.exe"#, "\(start)/Editor/Editor.lnk", pfanne)
        try link(#"C:\Program Files\Editor\editor.exe"#, "\(start)/Editor/Editor Safe Mode.lnk", pfanne, arguments: "-safe")
        try link(#"C:\Program Files\Editor\unins000.exe"#, "\(start)/Editor/Uninstall Editor.lnk", pfanne)
        try link(#"C:\windows\notepad.exe"#, "\(start)/Notepad.lnk", pfanne)
        try link(#"C:\Gone\gone.exe"#, "\(start)/Gone.lnk", pfanne)
        try link(#"C:\Tools\tool.exe"#, "\(start)/StartUp/Tool.lnk", pfanne)
        try write(Data("[InternetShortcut]".utf8), "\(start)/Steam/Steam Support Center.url", pfanne)

        try write(Data(SteamLibraryTests.manifest(271590, "Grand Theft Auto V Legacy", folder: "Grand Theft Auto V", played: 1_700_000_000).utf8),
                  "\(steam)/steamapps/appmanifest_271590.acf", pfanne)
        try write(Data(SteamLibraryTests.manifest(228980, "Steamworks Common Redistributables", folder: "Steamworks Shared").utf8),
                  "\(steam)/steamapps/appmanifest_228980.acf", pfanne)
        return pfanne
    }

    func write(_ data: Data, _ path: String, _ pfanne: Pfanne) throws {
        let url = pfanne.driveC.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    func link(_ target: String, _ path: String, _ pfanne: Pfanne, arguments: String? = nil) throws {
        try write(ShortcutBuilder.make(target: target, arguments: arguments), path, pfanne)
    }

    @Test func namesProgramsForTheDock() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        var pfanne = try makePfanne(scratch)
        func entries() -> [String: String] {
            let list = ProgramNames.list(for: ProgramScanner.programs(in: pfanne), in: pfanne)
            return Dictionary(uniqueKeysWithValues: list.split(separator: "|").map { entry in
                let parts = entry.split(separator: ">", omittingEmptySubsequences: false).map(String.init)
                #expect(parts.count == 2)
                return (parts[0], parts[1])
            })
        }
        let steam = #"C:\Program Files (x86)\Steam\"#, rockstar = #"C:\Program Files\Rockstar Games\"#
        var names = entries()
        #expect(names[steam] == "Steam")
        #expect(names[steam + "steam.exe"] == "Steam")
        #expect(names[steam + #"steamapps\common\"#]?.isEmpty == true)
        #expect(names[steam + #"steamapps\common\Grand Theft Auto V\"#] == "Grand Theft Auto V Legacy")
        #expect(names[rockstar + #"Launcher\"#] == "Rockstar Games Launcher")
        #expect(names[rockstar + #"Social Club\"#] == "Rockstar Games Launcher")
        // Two shortcuts to one program: the one without options.
        #expect(names[#"C:\Program Files\Editor\editor.exe"#] == "Editor")
        #expect(names[#"C:\Program Files\Editor\"#] == "Editor")

        // Two programs in one folder, one right on the drive, one on another drive.
        for file in ["Program Files/Editor/viewer.exe", "loose.exe"] { try write(Data("x".utf8), file, pfanne) }
        let outside = scratch.url.appending(path: "Disk/A\u{308}pfel", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: outside.appending(path: "game.exe"))
        let devices = pfanne.prefixURL.appending(path: "dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        for (letter, target) in ["c:": "../drive_c", "z:": "/", "d:": scratch.url.appending(path: "Disk").path] {
            try FileManager.default.createSymbolicLink(atPath: devices.appending(path: letter).path, withDestinationPath: target)
        }
        pfanne.settings.programList.added = [
            .init(path: #"C:\Program Files\Editor\viewer.exe"#, name: "View > All | Now"),
            .init(path: #"C:\loose.exe"#, name: "Loose"),
            .init(path: outside.appending(path: "game.exe").path, name: "Apples")
        ]
        names = entries()
        #expect(names[#"C:\Program Files\Editor\"#] == nil)
        #expect(names[#"C:\Program Files\Editor\editor.exe"#] == "Editor")
        #expect(names[#"C:\Program Files\Editor\viewer.exe"#] == "View - All - Now")
        #expect(names[#"C:\loose.exe"#] == "Loose")
        #expect(names[#"C:\"#] == nil)
        let apples = try #require(names.keys.first { $0.hasSuffix("game.exe") })
        #expect(Array(apples.utf8) == Array("D:\\\u{C4}pfel\\game.exe".utf8))
    }

    @Test func writesMacPathsAsWineDoes() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "Drives", engine: nil)
        let devices = pfanne.prefixURL.appending(path: "dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        #expect(WineDrives(pfanne: pfanne).windowsPath(for: URL(filePath: "/private/tmp")) == nil)
        try FileManager.default.createSymbolicLink(atPath: devices.appending(path: "z:").path, withDestinationPath: "/")
        let drives = WineDrives(pfanne: pfanne)
        #expect(drives.windowsPath(for: URL(filePath: "/private/tmp/a.exe")) == #"Z:\private\tmp\a.exe"#)
        #expect(drives.windowsPath(for: URL(filePath: "/Users/Shared/../x/a.exe")) == #"Z:\Users\x\a.exe"#)
    }

    @Test func keepsNamesUsable() throws {
        #expect(ProgramNames.clean(" A\nB\u{0} ") == "A B")
        #expect(ProgramNames.clean("|").isEmpty == false)
        #expect(ProgramNames.clean(String(repeating: "ü", count: 300)).utf8.count == 200)
        #expect(ProgramNames.clean("e\u{301}").utf8.count == 2)
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try PfanneStore(root: scratch.url.appending(path: "Pfannen")).create(name: "Many", engine: nil)
        try FileManager.default.createDirectory(at: pfanne.driveC, withIntermediateDirectories: true)
        #expect(ProgramNames.environment(for: pfanne).isEmpty)
        let many = (0..<2000).map { ProgramScanner.program(at: pfanne.driveC.appending(path: "Games/\($0)/game.exe"), name: "Game \($0)", in: pfanne) }
        let list = ProgramNames.list(for: many, in: pfanne)
        #expect(list.utf8.count <= ProgramNames.longestList && list.utf8.count > 29_000)
    }

    @Test func takesTheNewestSteamBannerUnlessTheUserChoseOne() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        func banner() -> String? {
            ProgramScanner.programs(in: pfanne).first { $0.id == "steam:271590" }?.banner?.path
                .replacingOccurrences(of: pfanne.driveC.path + "/\(steam)/", with: "")
        }
        func add(_ path: String, age: TimeInterval) throws {
            try write(Data("x".utf8), "\(steam)/\(path)", pfanne)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)],
                                                  ofItemAtPath: pfanne.driveC.appending(path: "\(steam)/\(path)").path)
        }
        #expect(banner() == nil)
        try add("appcache/librarycache/271590/library_hero.jpg", age: 100)
        #expect(banner() == "appcache/librarycache/271590/library_hero.jpg")
        try add("appcache/librarycache/271590/0a1b/library_hero.jpg", age: 50)
        try add("appcache/librarycache/271590/0a1b/library_hero_blur.jpg", age: 1)
        #expect(banner() == "appcache/librarycache/271590/0a1b/library_hero.jpg")
        try add("userdata/123/config/grid/271590_hero.png", age: 500)
        #expect(banner() == "userdata/123/config/grid/271590_hero.png")
    }

    @Test func findsProgramsOnceWithLaunchersLast() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let programs = ProgramScanner.programs(in: try makePfanne(scratch))
        #expect(programs.map(\.name) == ["Editor", "Editor Safe Mode", "Grand Theft Auto V Legacy", "Rockstar Games Launcher", "Steam"])
        #expect(programs.map(\.isLauncher) == [false, false, false, true, true])
        let gta = try #require(programs.first { $0.id == "steam:271590" })
        #expect(gta.executable?.lastPathComponent == "GTA5.exe")
        #expect(gta.lastStarted == Date(timeIntervalSince1970: 1_700_000_000))
        guard case .steam(271590, let steam) = gta.launch else { Issue.record("not started through Steam"); return }
        #expect(steam.lastPathComponent == "steam.exe")
    }

    @Test func findsSteamLibrariesOnOtherDrives() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        let disk = try scratch.tree("disk", ["Lib/steamapps/appmanifest_620.acf": SteamLibraryTests.manifest(620, "Portal 2", folder: "Portal 2")])
        let devices = pfanne.prefixURL.appending(path: "dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: devices.appending(path: "d:"), withDestinationURL: disk)
        try write(Data(#""libraryfolders" { "0" { "path" "C:\\Program Files (x86)\\Steam" } "1" { "path" "D:\\Lib" } "2" { "path" "Q:\\None" } }"#.utf8),
                  "\(steam)/steamapps/libraryfolders.vdf", pfanne)
        #expect(ProgramScanner.programs(in: pfanne).filter(\.isSteamGame).map(\.name) == ["Grand Theft Auto V Legacy", "Portal 2"])
    }

    @Test func ignoresADesktopThatIsALinkToTheMac() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        let desktop = pfanne.driveC.appending(path: "users/crossover/Desktop")
        let moved = scratch.url.appending(path: "MacDesktop")
        try FileManager.default.moveItem(at: desktop, to: moved)
        try FileManager.default.createSymbolicLink(at: desktop, withDestinationURL: moved)
        #expect(!ProgramScanner.programs(in: pfanne).contains { $0.name == "Rockstar Games Launcher" })
    }

    @Test func appliesTheUsersChanges() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        var pfanne = try makePfanne(scratch)
        let tool = pfanne.driveC.appending(path: "Tools/tool.exe")
        let entry = try #require(ProgramScanner.entryToRemember(for: tool, in: pfanne))
        #expect(entry == .init(path: #"C:\Tools\tool.exe"#, name: "tool"))
        pfanne.settings.programList.added = [entry]
        pfanne.settings.programList.launchers[#"path:c:\tools\tool.exe"#] = true
        pfanne.settings.programList.hidden = ["steam:271590"]
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        pfanne.settings.programList.lastStarted["steam:271590"] = started
        try pfanne.save()
        pfanne.settings = try PfanneSettings.decode(from: pfanne.settingsURL)

        let programs = ProgramScanner.programs(in: pfanne)
        #expect(programs.first { $0.name == "tool" }?.isLauncher == true)
        #expect(programs.first { $0.id == "steam:271590" }?.isHidden == true)
        #expect(programs.first { $0.id == "steam:271590" }?.lastStarted == started)
        #expect(ProgramScanner.entryToRemember(for: tool, in: pfanne) == nil)
    }

    @Test func listsProgramFilesToPickFrom() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        let outside = try scratch.tree("Mac", ["private.exe": "x"])
        try FileManager.default.createSymbolicLink(at: pfanne.driveC.appending(path: "users/crossover/Documents"), withDestinationURL: outside)
        let names = ProgramScanner.runnableFiles(in: pfanne).map(\.lastPathComponent)
        #expect(names.contains("steam.exe") && names.contains("tool.exe") && names.contains("GTA5.exe"))
        #expect(!names.contains("notepad.exe") && !names.contains("unins000.exe") && !names.contains("private.exe"))
        #expect(names.last == "vc_redist.exe" || names.last == "GTA5_BE.exe")
    }

    @Test func remembersOnlyInstalledPrograms() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        for path in ["Program Files/Editor/editor.exe", "Program Files/Editor/unins000.exe", "windows/notepad.exe", "Tools/game-setup.exe",
                     "users/crossover/AppData/Local/Temp/x.exe", "Tools/package.msi"] {
            #expect(ProgramScanner.entryToRemember(for: pfanne.driveC.appending(path: path), in: pfanne) == nil, "\(path)")
        }
        #expect(ProgramScanner.entryToRemember(for: URL(filePath: "/Users/me/Downloads/game.exe"), in: pfanne) == nil)
    }

    @Test func comparesPathsHoweverTheyAreWritten() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let pfanne = try makePfanne(scratch)
        let devices = pfanne.prefixURL.appending(path: "dosdevices")
        try FileManager.default.createDirectory(at: devices, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: devices.appending(path: "z:"), withDestinationURL: URL(filePath: "/"))
        let file = pfanne.driveC.appending(path: "Tools/tool.exe")
        let expected = #"c:\tools\tool.exe"#
        #expect(WindowsPath.key(for: file, in: pfanne) == expected)
        #expect(WindowsPath.key(for: file.path, in: pfanne) == expected)
        #expect(WindowsPath.key(for: #"C:\Tools\\TOOL.exe"#, in: pfanne) == expected)
        #expect(WindowsPath.key(for: "Z:" + file.path.replacingOccurrences(of: "/", with: "\\"), in: pfanne) == expected)
        #expect(WindowsPath.url(for: #"C:\..\..\x"#, in: pfanne) == nil)
        #expect(WindowsPath.url(for: #"\\server\x"#, in: pfanne) == nil)
    }

    @Test func findsGamesWithSuspiciousNames() throws {
        let scratch = try Scratch(); defer { scratch.remove() }
        let crash = try scratch.tree("crash", ["CrashBandicootNSaneTrilogy.exe": "game", "UnityCrashHandler64.exe": "a much bigger helper"])
        #expect(ProgramScanner.mainExecutable(in: crash)?.lastPathComponent == "CrashBandicootNSaneTrilogy.exe")
        let only = try scratch.tree("only", ["setup.exe": "x"])
        #expect(ProgramScanner.mainExecutable(in: only)?.lastPathComponent == "setup.exe")
        for name in ["SteamSetup", "GameInstaller", "EpicInstaller-1", "setup_game_1.0", "vcredist_x64"] {
            #expect(ProgramScanner.isInstaller(URL(filePath: "/\(name).exe")), "\(name)")
        }
        for name in ["Setupland", "Reinstallation", "Crash"] {
            #expect(!ProgramScanner.isInstaller(URL(filePath: "/\(name).exe")), "\(name)")
        }
    }

    @Test func tellsUninstallersFromGames() {
        for name in ["Uninstall Game", "Game Uninstaller", "Read Me", "Game Website"] {
            #expect(ProgramScanner.isUninstaller(name: name, target: #"c:\g\g.exe"#), "\(name)")
        }
        for name in ["Unravel", "Manual Samuel", "Installation 01", "Untitled Goose Game"] {
            #expect(!ProgramScanner.isUninstaller(name: name, target: #"c:\g\g.exe"#), "\(name)")
        }
    }
}
