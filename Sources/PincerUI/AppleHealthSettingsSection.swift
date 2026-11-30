#if os(iOS)
import PincerKit
import SwiftUI
import UIKit
#if canImport(HealthKit)
import HealthKit
#endif

/// Settings → Apple Health (iPhone and iPad): says plainly that Pincer works with the Apple Health app,
/// what it reads and why, and which Gateways may ask (App Review 2.5.1). The switches stay in each
/// Gateway's This Device page, and access is managed in the system's Health settings.
struct AppleHealthSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openGatewaySettings) private var openGatewaySettings
    @Environment(\.closeAppSettings) private var closeAppSettings

    var body: some View {
        Section {
            Label {
                Text("Pincer works with the Apple Health app", bundle: .module).font(.headline)
            } icon: {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
            }
            .accessibilityIdentifier("apple-health-intro")
            Text(Self.purpose)
                .font(.callout)
                .foregroundStyle(.secondary)
            if !Self.isAvailable {
                Label(L("Apple Health isn't available on this device."), systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Apple Health", bundle: .module)
        }
        Section {
            ForEach([DeviceCapability.health, .healthData]) { cap in
                VStack(alignment: .leading, spacing: 2) {
                    Text(DeviceModePage.title(cap))
                    Text(DeviceModePage.detail(cap)).font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("What Pincer can read", bundle: .module)
        } footer: {
            Text(Self.readOnlyNote)
        }
        Section {
            if self.app.gateways.isEmpty {
                Text("Add a Gateway to choose whether its agents can ask for Apple Health data.", bundle: .module)
                    .foregroundStyle(.secondary)
            }
            ForEach(self.app.gateways, id: \.id) { gateway in
                Button { self.openDeviceMode(gateway) } label: {
                    LabeledContent {
                        Text(gateway.deviceNode.settings.appleHealthSharing.label)
                    } label: {
                        Text(verbatim: gateway.profile.name).foregroundStyle(.primary)
                    }
                }
                .accessibilityHint(L("Opens This Device for this Gateway, where Apple Health is turned on or off."))
            }
        } header: {
            Text("Gateways", bundle: .module)
        } footer: {
            Text("Turn Apple Health on or off for each Gateway in Gateway Settings → This Device.", bundle: .module)
        }
        Section {
            Button(L("Open Pincer in Settings")) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } footer: {
            Text("Opens Pincer in the Settings app. To review or remove what Pincer can read from Apple Health, go to Settings → Health → Data Access & Devices → Pincer.", bundle: .module)
        }
    }

    static var purpose: String {
        L("When you turn it on for a Gateway, Pincer reads data from the Apple Health app, such as steps, sleep, heart rate and workouts, and sends it to that Gateway when one of its agents asks, so the agent can answer questions about your health and fitness.")
    }

    static var readOnlyNote: String {
        L("Pincer only reads Health data. It never writes to Apple Health, never reads clinical records or workout routes, never reads Health data in the background, and never uses it for advertising. Health data goes only to your own Gateway and its AI provider, never to the Pincer developer. Both options are off until you turn them on.")
    }

    static var isAvailable: Bool {
        #if canImport(HealthKit)
        HKHealthStore.isHealthDataAvailable()
        #else
        false
        #endif
    }

    private func openDeviceMode(_ gateway: GatewayStore) {
        let opener = self.openGatewaySettings
        self.closeAppSettings(then: { opener(gateway, at: .deviceMode) })
    }
}
#endif
