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

// Help that opens the DefenseClaw documentation, following Apple's Human
// Interface Guidelines for help:
// - The system help button (HelpLink), at most one per window, in the lower
//   corner opposite a dialog's dismissal buttons, or a lower corner of a
//   settings pane or view; never in a toolbar or status bar, and with no
//   text introducing it.
// - It opens the topic for the current context, or the documentation's top
//   level when no topic applies.
// - Inline "Learn More" links for a specific state or choice.
// The topics live in DocsLinks; see DataLayer/DocsLinks.swift.

import SwiftUI

/// The system help button for a view or sheet. Shows nothing on a 0.x
/// runtime, whose behavior the published documentation no longer describes.
struct DocsHelpButton: View {
    @Environment(AppState.self) private var appState
    let link: DocsLink

    init(_ link: DocsLink) {
        self.link = link
    }

    var body: some View {
        if DocsLinks.applies(toRuntimeVersion: appState.installedRuntimeVersion) {
            HelpLink(destination: link.url)
                .help(link.tooltip)
                .accessibilityLabel("Help")
                .accessibilityHint(link.tooltip)
        }
    }
}

/// The lower-trailing corner of a view or settings pane, holding its help
/// button. Placed in the layout, below the content, so it never covers it.
struct DocsHelpFooter: View {
    let link: DocsLink

    init(_ link: DocsLink) {
        self.link = link
    }

    var body: some View {
        HStack {
            Spacer()
            DocsHelpButton(link)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// An inline link to the section of the documentation that explains a
/// state or choice. "Learn More" unless a more specific title reads better.
struct DocsLearnMoreLink: View {
    @Environment(AppState.self) private var appState
    let link: DocsLink
    let title: String

    init(_ link: DocsLink, title: String = "Learn More") {
        self.link = link
        self.title = title
    }

    init(_ topic: DocsLinks.Topic, title: String = "Learn More") {
        self.init(DocsLinks.topic(topic), title: title)
    }

    var body: some View {
        if DocsLinks.applies(toRuntimeVersion: appState.installedRuntimeVersion) {
            Link(title, destination: link.url)
                .help(link.tooltip)
                .accessibilityHint(link.tooltip)
        }
    }
}

/// Text in which documentation URLs (and only those, see
/// DocsLinks.linkableURL) are clickable. For command output and log lines,
/// which the runtime fills with notices such as
/// "see https://cisco-ai-defense.github.io/defenseclaw/docs/…".
struct DocsLinkedText: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(Self.attributed(text))
    }

    static func attributed(_ text: String) -> AttributedString {
        let ranges = DocsLinks.linkRanges(in: text)
        guard !ranges.isEmpty else { return AttributedString(text) }
        var result = AttributedString()
        var cursor = text.startIndex
        for (range, url) in ranges {
            result += AttributedString(String(text[cursor..<range.lowerBound]))
            var link = AttributedString(String(text[range]))
            link.link = url
            result += link
            cursor = range.upperBound
        }
        result += AttributedString(String(text[cursor...]))
        return result
    }
}
