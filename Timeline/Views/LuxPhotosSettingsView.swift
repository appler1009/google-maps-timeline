import SwiftUI
import LuxShared

struct LuxPhotosSettingsView: View {
    @Bindable private var link = LuxPhotoLink.shared
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var addressRejected = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Status") {
                        Text(link.statusMessage)
                            .foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    if link.isPaired {
                        Button("Refresh connection", action: refresh)
                        Button("Unpair", role: .destructive) {
                            link.unpair()
                        }
                    }
                } header: {
                    Text("Lux")
                } footer: {
                    Text("Keep Lumen or Lux open with the libraries you want Timeline to search, with its iPhone Companion turned on.")
                }

                // Also while the paired Mac can't be reached, so moving to
                // another one doesn't need unpairing first.
                if !link.isConnected || link.pendingPairingId != nil {
                    pairingSection
                }

                if link.isPaired {
                    remoteSection
                }

                if link.isPaired {
                    librariesSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Lux Photos")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                // Trailing, to match Tracking and iCloud Sync — "Done" confirms,
                // it does not cancel.
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .dismissesOnEscape { dismiss() }
            .onAppear {
                NSLog("[Timeline] LuxPhotosSettingsView appeared")
                TimelineLog.info("lux settings view appeared", [
                    "paired": "\(link.isPaired)",
                    "hosts": "\(link.browser.discovered.count)",
                    "status": link.statusMessage,
                ])
                address = link.paired?.remoteAddress ?? ""
                link.start()
                Task { await link.reconnectIfPossible() }
            }
        }
        .frame(minWidth: 420, idealWidth: 480, minHeight: 460, idealHeight: 560)
    }

    @ViewBuilder
    private var pairingSection: some View {
        Section("Pair") {
            if link.pendingPairingId != nil {
                Text("Enter the 6-digit code shown on your Mac")
                    .foregroundStyle(Palette.muted)
                TextField("Code", text: $link.confirmationCode)
                    .onKeyPress(.escape) {
                        dismiss()
                        return .handled
                    }
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .textFieldStyle(.roundedBorder)
                Button("Confirm") {
                    Task { await link.confirmPairing() }
                }
                .disabled(link.confirmationCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 6 || link.isBusy)
            } else {
                if link.browser.isBlocked {
                    Text("Allow Local Network for Timeline in the system’s privacy settings to find your Mac.")
                        .foregroundStyle(Palette.muted)
                } else if link.browser.discovered.isEmpty {
                    Text("No Mac found on this Wi-Fi.")
                        .foregroundStyle(Palette.muted)
                }
                ForEach(link.browser.discovered) { host in
                    Button {
                        Task { await link.beginPairing(with: host) }
                    } label: {
                        HStack {
                            Image(systemName: "photo.on.rectangle")
                            Text(host.name)
                            Spacer()
                            Text("Pair")
                                .foregroundStyle(Palette.water)
                        }
                    }
                    .disabled(link.isBusy)
                }
                Button("Search again") { link.browser.restart() }
                if !link.isPaired {
                    addressField
                    Button("Pair at this address", action: pairAtAddress)
                        .disabled(link.isBusy || typedAddress.isEmpty)
                }
            }
        }
    }

    private var remoteSection: some View {
        Section {
            addressField
            if isAddressSaved {
                Label("Address saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("address-saved")
            } else {
                Button("Save address", action: saveAddress)
                    // Nothing typed and nothing saved: there is nothing to do.
                    .disabled(typedAddress.isEmpty && link.paired?.remoteAddress == nil)
            }
        } header: {
            Text("Away from home")
        } footer: {
            Text("Your Mac’s Tailscale name or IP address, used when it isn’t on this Wi-Fi. Add “:port” if it doesn’t use \(String(LuxDiscoveredHost.companionPort)).")
        }
    }

    private func saveAddress() {
        addressRejected = !link.setRemoteAddress(address)
    }

    private func pairAtAddress() {
        guard !link.isBusy, !typedAddress.isEmpty else { return }
        guard let host = LuxDiscoveredHost.at(address: address) else {
            addressRejected = true
            return
        }
        Task { await link.beginPairing(with: host) }
    }

    private var typedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What is in the field is what is stored.
    private var isAddressSaved: Bool {
        !typedAddress.isEmpty && typedAddress == link.paired?.remoteAddress
    }

    @ViewBuilder
    private var addressField: some View {
        TextField("Address", text: $address, prompt: Text("mac.tailnet.ts.net"))
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
            .onChange(of: address) { _, _ in addressRejected = false }
            // Return does what the button under the field does.
            .submitLabel(.done)
            .onSubmit {
                if link.isPaired { saveAddress() } else { pairAtAddress() }
            }
        if addressRejected {
            Text("That isn’t an address.")
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private var librariesSection: some View {
        Section {
            if link.libraries.isEmpty {
                Text("No open libraries. Open one in Lumen or Lux on your Mac.")
                    .foregroundStyle(Palette.muted)
            } else {
                ForEach(link.libraries) { library in
                    Toggle(isOn: Binding(
                        get: { link.paired?.linkedLibraryIds.contains(library.id) == true },
                        set: { link.setLibraryLinked(library.id, linked: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library.displayName)
                            Text(Self.lockCaption(for: library))
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
        } header: {
            Text("Libraries")
        } footer: {
            Text("Timeline queries linked libraries for photos near each visit’s time and location.")
        }
    }

    private func refresh() {
        Task { await link.reconnectIfPossible() }
    }

    /// Lux leaves `isUnlocked == false` for unprotected libraries (no DEK to load). Only
    /// password-protected libraries use Locked/Unlocked; plain libraries are just Open.
    private static func lockCaption(for library: CompanionLibrary) -> String {
        if library.isProtected {
            return library.isUnlocked ? "Unlocked" : "Locked"
        }
        return "Open"
    }
}
