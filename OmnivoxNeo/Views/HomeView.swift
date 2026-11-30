import SwiftUI

struct HomeView: View {
    private enum Tab: Hashable {
        case schedule
        case lea
        case mio
        case me
        case neoApps
    }

    @ObservedObject var model: AppModel
    @StateObject private var lea: LeaStore
    @StateObject private var mio: MioStore
    @State private var selection: Tab
    @ObservedObject private var neoInbox = NeoAppImportInbox.shared

    init(model: AppModel) {
        self.model = model
        // One store per profile, built from that profile's own cookie jar, so
        // Léa is the same signed-in student as the rest of the app.
        _lea = StateObject(
            wrappedValue: LeaStore(
                institution: model.institution,
                websiteDataStore: model.portalWebsiteDataStore
            )
        )
        _mio = StateObject(
            wrappedValue: MioStore(
                institution: model.institution,
                websiteDataStore: model.portalWebsiteDataStore
            )
        )

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo-neo-apps") {
            _selection = State(initialValue: .neoApps)
        } else if ProcessInfo.processInfo.arguments.contains("--demo-me") {
            _selection = State(initialValue: .me)
        } else {
            _selection = State(initialValue: .schedule)
        }
        #else
        _selection = State(initialValue: .schedule)
        #endif
    }

    /// Each tab is a destination with its own navigation state.
    ///
    /// Agenda and Updates used to sit here too. They were two views of the same
    /// portal data — dated items and freshly-changed items — and splitting them
    /// across two tabs meant a student had to guess which one held the thing
    /// they half-remembered. They are now one screen behind the bell on Home.
    var body: some View {
        NeoTabScaffold(selection: $selection, items: [
            NeoTabItem(id: Tab.schedule, title: Loc.text("Home"), symbol: "house.fill"),
            NeoTabItem(id: Tab.lea, title: Loc.text(model.institution.conventions.courseworkDisplayName), symbol: "books.vertical.fill", badge: lea.unreadCount),
            NeoTabItem(id: Tab.mio, title: Loc.text(model.institution.conventions.messagingDisplayName), symbol: "envelope.fill", badge: mio.unreadCount),
            NeoTabItem(id: Tab.neoApps, title: "Neo Apps", symbol: "square.grid.2x2.fill"),
            NeoTabItem(id: Tab.me, title: Loc.text("Account"), symbol: "person.crop.circle.fill")
        ]) { tab in
            switch tab {
            case .schedule: ScheduleView(model: model)
            case .lea: LeaView(model: model, store: lea)
            case .mio: MioView(model: model, store: mio)
            case .neoApps:
                if let profileID = model.activeProfileID {
                    NeoAppsView(profileID: profileID,
                                profileName: model.activeProfile?.accountLabel ?? Loc.text("Account"),
                                canPresent: model.screen == .schedule)
                } else {
                    ContentUnavailableView("Neo Apps", systemImage: "square.grid.2x2", description: Text("Sign in to use Neo Apps.", tableName: "NeoApps"))
                }
            case .me: MeView(model: model)
            }
        }
        .onChange(of: neoInbox.pending.first?.id, initial: true) { _, id in
            if id != nil && model.screen == .schedule { selection = .neoApps }
        }
        .onChange(of: model.screen) { _, screen in
            if screen == .schedule && !neoInbox.pending.isEmpty { selection = .neoApps }
        }
        // Said once, over everything, rather than per screen. Which half of
        // the app is real right now is a fact about the session, not about
        // whichever tab happens to be open.
        .environment(\.sessionLimitation, model.limitation)
        .safeAreaInset(edge: .top, spacing: 0) {
            if let limitation = model.limitation {
                SessionLimitationBanner(limitation: limitation) {
                    model.signInNow()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.limitation)
        .onAppear {
            // Handed over here rather than looked up later: a sheet's
            // coordinator is built before it has an environment to read.
            LeaWebSession.shared.adopt(model.portalWebsiteDataStore)
        }
        // Léa clips its course names to fit its own card and prints what is
        // left in capitals. The timetable already carries the whole name, so
        // it is lent to Léa rather than shown twice in two shapes.
        .onChange(of: model.courses, initial: true) {
            lea.adoptCourseTitles(
                model.courses.map { (label: $0.courseLabel ?? "", title: $0.title) }
            )
        }
        // Léa is read ahead of the tap, so its badge is right before anyone
        // looks at it and the tab opens on courses rather than on "Opening
        // Léa…". Held until the schedule's own read has settled: both drive the
        // same portal session through a web view of their own, and overlapping
        // them is how one navigation lands on the other's page.
        // The demo has no session, so neither of these may go near the
        // portal. Filled from fixtures instead, once, as soon as the tab bar
        // exists — a tour that shows a working timetable next to two tabs
        // that error is a tour of a broken app.
        .task(id: model.isDemoMode) {
            guard model.isDemoMode else { return }
            lea.loadDemoFixtures()
            mio.loadDemoFixtures()
        }
        .task(id: model.portalIsIdle) {
            guard model.portalIsIdle, !model.isDemoMode else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, model.portalIsIdle else { return }
            lea.loadIfNeeded()
            // Mail reads on the same schedule and for the same reason: the
            // badge should be right before anybody looks at it, and neither
            // should hold up the first screen of the app. Staggered behind Léa
            // because both drive a web view through the same signed-in session.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, model.portalIsIdle else { return }
            mio.loadIfNeeded()
        }
        .neoSheet(isPresented: $model.showTOTPSetupPrompt) {
            FirstTimeTOTPPromptView(model: model)
                // A swipe down is an answer too. Without this it was the one
                // remaining way to be asked again tomorrow.
                .onDisappear { model.markTOTPPromptShown() }
        }
    }
}
