import AppKit
import Foundation
import SwiftUI

struct AboutSettingsPane: View {
    private let metadata: AboutAppMetadata
    private let canCheckForUpdates: Bool
    private let onCheckForUpdates: () -> Void

    init(
        metadata: AboutAppMetadata = .current,
        canCheckForUpdates: Bool = false,
        onCheckForUpdates: @escaping () -> Void = {}
    ) {
        self.metadata = metadata
        self.canCheckForUpdates = canCheckForUpdates
        self.onCheckForUpdates = onCheckForUpdates
    }

    private var copyrightText: String {
        let currentYear = max(2024, Calendar(identifier: .gregorian).component(.year, from: Date()))
        return currentYear > 2024
            ? "Copyright © 2024-\(currentYear) SlippinDylan Studio"
            : "Copyright © 2024 SlippinDylan Studio"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)

            VStack(spacing: 10) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 112, height: 112)

                Text("Palmos")
                    .font(.system(size: 30, weight: .bold))

                Text(metadata.versionDescription)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 22)
                    .background(
                        Color(nsColor: .quaternarySystemFill),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .padding(.bottom, 6)

                Button("Check for Updates…", action: onCheckForUpdates)
                    .disabled(canCheckForUpdates == false)
            }

            Spacer(minLength: 20)

            Text(copyrightText)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct AboutAppMetadata: Equatable {
    static var current: AboutAppMetadata {
        AboutAppMetadata(infoDictionary: Bundle.main.infoDictionary ?? [:])
    }

    let shortVersion: String?
    let build: String?

    init(infoDictionary: [String: Any]) {
        shortVersion = Self.nonEmptyString(
            infoDictionary["CFBundleShortVersionString"]
        )
        build = Self.nonEmptyString(infoDictionary["CFBundleVersion"])
    }

    var versionDescription: String {
        guard let shortVersion else { return "—" }
        guard let build else { return shortVersion }
        return "\(shortVersion) (\(build))"
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let value = value as? String, value.isEmpty == false else {
            return nil
        }
        return value
    }
}
