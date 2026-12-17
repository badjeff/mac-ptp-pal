// Copyright (c) 2026 badjeff
// SPDX-License-Identifier: MIT

import PTPCore
import SwiftUI

/// Live pad preview: a rectangle with one dot per tracked contact.
/// Layout follows the GeometryReader/Path idiom from MousePollingRateTool.
@MainActor
struct TouchPreviewView: View {
    @ObservedObject var preview: TouchPreviewState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let scale = min(geo.size.width / preview.padWidthMM,
                                geo.size.height / preview.padHeightMM)
                let w = preview.padWidthMM * scale
                let h = preview.padHeightMM * scale

                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(nsColor: .controlBackgroundColor))
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.45), lineWidth: 1)

                    // Faint centre lines make motion easier to judge.
                    Path { path in
                        path.move(to: CGPoint(x: w / 2, y: 0))
                        path.addLine(to: CGPoint(x: w / 2, y: h))
                        path.move(to: CGPoint(x: 0, y: h / 2))
                        path.addLine(to: CGPoint(x: w, y: h / 2))
                    }
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 1)

                    ForEach(preview.contacts) { contact in
                        let x = contact.xMM * scale
                        let y = contact.yMM * scale
                        Circle()
                            .fill(contact.tip ? Color.accentColor : Color.secondary.opacity(0.35))
                            .frame(width: contact.tip ? 42 : 27,
                                   height: contact.tip ? 42 : 27)
                            .overlay {
                                Circle()
                                    .stroke(Color.white.opacity(0.75), lineWidth: 1)
                                    .frame(width: contact.tip ? 42 : 27,
                                           height: contact.tip ? 42 : 27)
                            }
                            .position(x: x, y: y)
                        Text("\(Int(contact.id) + 1)")
                            .font(.system(size: 27, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .position(x: x, y: y)
                    }
                }
                .frame(width: w, height: h)
                .clipped()
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .frame(height: 220)

            HStack {
                Text(preview.statusLine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Text(preview.modeLabel).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
