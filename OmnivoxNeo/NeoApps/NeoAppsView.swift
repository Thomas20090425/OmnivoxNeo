import SwiftUI
import UniformTypeIdentifiers

private struct NeoAppLaunch: Identifiable {
    let id = UUID()
    let registration: NeoAppRegistration
    let context: NeoAppContext
}

struct NeoAppsView: View {
    let profileID: UUID
    let profileName: String
    let canPresent: Bool
    @ObservedObject private var inbox = NeoAppImportInbox.shared
    @ObservedObject private var language = AppLanguageStore.shared
    @State private var launch: NeoAppLaunch?
    @State private var queuedLaunch: NeoAppLaunch?
    @State private var presentedContext: NeoAppContext?
    @State private var showsImporter = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Neo Apps")
                    .font(.largeTitle.weight(.semibold))
                Label(profileName, systemImage: "person.crop.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 18)

            if let pending = inbox.pending.first {
                Button { showsImporter = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(pending.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("Choose App", tableName: "NeoApps").font(.caption)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                    .padding(14)
                    .background(Neo.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(NeoControlStyle())
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }

            NeoAppLauncherGrid(apps: NeoAppRegistry.all, onOpen: open)
        }
        .background(NeoBackground())
        .neoFileDrop(isEnabled: canPresent && launch == nil, allowedContentTypes: [.pdf, .plainText]) { files in
            files.forEach { inbox.receive($0) }
        }
        .onChange(of: inbox.pending.first?.id, initial: true) { _, id in
            if id != nil && canPresent && launch == nil && queuedLaunch == nil { showsImporter = true }
        }
        .onChange(of: canPresent) { _, allowed in
            if allowed && !inbox.pending.isEmpty && launch == nil { showsImporter = true }
            if !allowed {
                queuedLaunch?.context.close()
                queuedLaunch = nil
                showsImporter = false
                presentedContext?.close()
                presentedContext = nil
                launch = nil
            }
        }
        .neoSheet(isPresented: Binding(get: { showsImporter && canPresent }, set: { showsImporter = $0 }), onDismiss: {
            if let next = queuedLaunch {
                queuedLaunch = nil
                if canPresent { present(next) } else { next.context.close() }
            }
        }) {
            if let item = inbox.pending.first {
                importChooser(item)
            }
        }
        #if os(iOS)
        .neoFullScreenCover(item: $launch, onDismiss: appDidClose) { launch in
            NeoAppRuntimeView(registration: launch.registration, context: launch.context)
                .neoInteractiveDismissDisabled()
        }
        #else
        .neoSheet(item: $launch, onDismiss: appDidClose) { launch in
            NeoAppRuntimeView(registration: launch.registration, context: launch.context)
                .frame(minWidth: 620, minHeight: 640)
                .neoInteractiveDismissDisabled()
        }
        #endif
        .neoAlert(NeoAppStrings.text("Could Not Complete Action"), isPresented: Binding(get: { canPresent && !showsImporter && launch == nil && (errorMessage != nil || inbox.errorMessage != nil) }, set: { if !$0 { errorMessage = nil; inbox.errorMessage = nil } })) {
            Button(NeoAppStrings.text("OK"), role: .cancel) { errorMessage = nil; inbox.errorMessage = nil }
        } message: { Text(errorMessage ?? inbox.errorMessage ?? "") }
    }

    private func open(_ app: NeoAppRegistration) {
        guard canPresent, app.manifest.supportsCurrentDevice else { return }
        do { present(NeoAppLaunch(registration: app, context: try NeoAppContext(manifest: app.manifest, profileID: profileID))) }
        catch { errorMessage = error.localizedDescription }
    }

    private func present(_ app: NeoAppLaunch) {
        presentedContext = app.context
        launch = app
    }

    private func appDidClose() {
        presentedContext?.close()
        presentedContext = nil
        if canPresent && queuedLaunch == nil && !inbox.pending.isEmpty { showsImporter = true }
    }

    private func importChooser(_ item: NeoAppIncomingDocument) -> some View {
        NeoNavigationStack{
            NeoList {
                Section {
                    Label(item.name, systemImage: "doc")
                    LabeledContent(NeoAppStrings.text("Account"), value: profileName)
                } footer: {
                    Text("This file will be copied into the selected app for this account.", tableName: "NeoApps")
                }
                Section(NeoAppStrings.text("Import Into")) {
                    ForEach(NeoAppRegistry.all) { app in
                        let eligible = app.manifest.supportsCurrentDevice && app.manifest.supportsImport(of: item.type)
                        Button {
                            guard canPresent, queuedLaunch == nil,
                                  inbox.pending.contains(where: { $0.id == item.id }) else { return }
                            do {
                                let context = try NeoAppContext(manifest: app.manifest, profileID: profileID)
                                _ = try context.importDocument(from: item.url)
                                inbox.discard(item)
                                queuedLaunch = NeoAppLaunch(registration: app, context: context)
                                showsImporter = false
                            } catch { errorMessage = error.localizedDescription }
                        } label: {
                            HStack(spacing: 12) {
                                NeoAppLauncherIcon(manifest: app.manifest, size: 38)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(app.manifest.name)
                                    if !eligible {
                                        Text(app.manifest.supportsCurrentDevice ? NeoAppStrings.text("Does not accept this file type") : NeoAppStrings.text("Unavailable on this device"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .disabled(!eligible)
                    }
                }
            }
            .neoNavigationTitle(NeoAppStrings.text("Import Into"))
            .neoToolbar {
                NeoToolbarItem(placement: .cancellationAction) {
                    Button(NeoAppStrings.text("Later")) { showsImporter = false }
                }
                NeoToolbarItem(placement: .destructiveAction) {
                    Button(NeoAppStrings.text("Discard"), role: .destructive) { inbox.discard(item); showsImporter = false }
                }
            }
            .neoAlert(NeoAppStrings.text("Could Not Complete Action"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button(NeoAppStrings.text("OK"), role: .cancel) { errorMessage = nil }
            } message: { Text(errorMessage ?? "") }
        }
    }
}

