// Copyright 2026 Cisco Systems, Inc. and its affiliates
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// SPDX-License-Identifier: Apache-2.0

// In-window toasts: the TUI's auto-dismissing notices (tui/widgets/toasts.py).
// A menu action such as Copy Last Output reports here because macOS shows no
// notification banner for the frontmost app, so a system notification alone
// left those actions without any visible result.

import SwiftUI

struct AppToast: Identifiable, Equatable, Sendable {
    enum Level: String, Sendable {
        case info, success, warn, error

        /// toasts.py TTL_INFO / TTL_SUCCESS / TTL_WARN / TTL_ERROR.
        var lifetime: TimeInterval {
            switch self {
            case .info, .success: 4
            case .warn: 6
            case .error: 8
            }
        }
    }

    /// toasts.py MAX_TOASTS.
    static let maximumVisible = 3

    let id: UUID
    var level: Level
    var message: String

    init(id: UUID = UUID(), level: Level, message: String) {
        self.id = id
        self.level = level
        self.message = message
    }

    /// The stack after a new toast: newest last, at most three.
    static func stack(_ current: [AppToast], adding toast: AppToast) -> [AppToast] {
        Array((current + [toast]).suffix(maximumVisible))
    }
}

struct ToastOverlay: View {
    let toasts: [AppToast]
    let dismiss: (AppToast) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            ForEach(toasts) { toast in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: symbol(toast.level))
                        .foregroundStyle(color(toast.level))
                    Text(toast.message)
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        dismiss(toast)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: 420, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color(toast.level).opacity(0.35)))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .animation(.easeOut(duration: 0.18), value: toasts)
    }

    private func symbol(_ level: AppToast.Level) -> String {
        switch level {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private func color(_ level: AppToast.Level) -> Color {
        switch level {
        case .info: Cisco.blue
        case .success: Cisco.green
        case .warn: Cisco.orange
        case .error: Cisco.red
        }
    }
}
