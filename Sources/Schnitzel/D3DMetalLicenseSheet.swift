//
//  D3DMetalLicenseSheet.swift
//  Schnitzel
//
//  This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
//

import SchnitzelKit
import SwiftUI

/// Shown once at the first start: Schnitzel includes Apple's D3DMetal, under Apple's license.
struct D3DMetalLicenseSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        DesignSheet(title: "Use Apple's D3DMetal?") {
            Text("DirectX 12 games need D3DMetal to run well, and so do some for DirectX 11. It comes with Schnitzel, but it's Apple's software, not part of Schnitzel, and has its own license. Choosing Accept means you agree to Apple's license.")
                .font(.system(size: 13))
                .lineSpacing(2)
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            PageSection {
                SettingRow(title: "Apple's license for D3DMetal \(model.bundledD3DMetal?.version ?? "")") {
                    Button("View License") {
                        if let license = model.bundledD3DMetal?.license { NSWorkspace.shared.open(license) }
                    }
                    .buttonStyle(.pill)
                }
            }
            Text("Without it, those games may not run. Older ones don't need it. You can install D3DMetal later in Components.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Use Without D3DMetal") { Task { await model.answerD3DMetal(accepted: false) } }.buttonStyle(.pill)
            Button("Accept") { Task { await model.answerD3DMetal(accepted: true) } }.buttonStyle(.primaryPill)
        }
    }
}
