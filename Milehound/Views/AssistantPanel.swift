import SwiftUI

/// Where the Ask panel sits for each posture. Never across the hinge.
enum AssistantPanelStyle: Equatable {
    /// iPhone, closed cover (portrait and landscape), SE landscape, upright Duo, narrow Split View.
    case bottomPanel
    /// Open Duo book and wide landscape iPhone: the trailing pane.
    case bookPane
    /// Full-size iPad: a `floatingPanelWidth` panel on the trailing edge.
    case floating

    static func resolve(_ layout: MilehoundLayoutSnapshot) -> AssistantPanelStyle {
        switch layout.layoutClass {
        case .phone: return .bottomPanel
        case .phoneLandscape: return layout.isPhoneBook ? .bookPane : .bottomPanel
        case .duoOpen: return layout.isLandscape ? .bookPane : .bottomPanel
        case .pad: return .floating
        }
    }

    /// Width of the region the side panel lives in. Book: one pane (the hinge gutter is excluded).
    static func regionWidth(for style: AssistantPanelStyle, containerWidth: CGFloat) -> CGFloat {
        switch style {
        case .bottomPanel: return containerWidth
        case .bookPane: return max(0, (containerWidth - GlassTokens.hingeGutter) / 2)
        case .floating: return min(containerWidth, GlassTokens.floatingPanelWidth + 2 * sideInset)
        }
    }

    static let sideInset: CGFloat = 16
}

/// One Ask panel at a time. The bottom style goes through `GlassMorphPanelPresenter`;
/// side styles are drawn by `.assistantPanelHost()`. A posture change moves the same session.
@MainActor
@Observable
final class AssistantPanelPresenter {
    static let shared = AssistantPanelPresenter()
    static let accessibilityID = "assistant.panel"

    private(set) var session: AssistantSession?
    private(set) var style: AssistantPanelStyle?
    @ObservationIgnored private var isSwitching = false

    func present(contextVehicleID: UUID?, layout: MilehoundLayoutSnapshot) {
        guard session == nil, !TripRecordingService.sessionIsActive else { return }
        session = AssistantSession(contextVehicleID: contextVehicleID)
        show(.resolve(layout))
    }

    func relayout(_ layout: MilehoundLayoutSnapshot) {
        guard session != nil, let style else { return }
        let next = AssistantPanelStyle.resolve(layout)
        guard next != style else { return }
        if style == .bottomPanel {
            isSwitching = true
            GlassMorphPanelPresenter.shared.dismissImmediately()
            isSwitching = false
        }
        show(next)
    }

    func dismiss() {
        guard session != nil else { return }
        if style == .bottomPanel {
            isSwitching = true
            GlassMorphPanelPresenter.shared.dismissImmediately()
            isSwitching = false
        }
        clear()
    }

    func openSource(_ destination: AssistantSession.SourceDestination) {
        dismiss()
        switch destination {
        case .vehicle(let id): TabSelection.shared.openVehicleCare(vehicleID: id)
        case .stats: TabSelection.shared.openStats()
        case .trips: TabSelection.shared.openTrips()
        case .tripsInMonth(let month): TabSelection.shared.openTrips(search: TripNaturalSearch.searchText(for: month))
        }
    }

    /// Commute hint: Settings → Places, where Home and Work are saved.
    func openPlaces() {
        dismiss()
        TabSelection.shared.openSettings(pane: .places)
    }

    private func show(_ next: AssistantPanelStyle) {
        guard let session else { return }
        style = next
        guard next == .bottomPanel else { return }
        GlassMorphPanelPresenter.shared.present(
            accessibilityID: Self.accessibilityID,
            onDismissed: { [weak self] in
                guard let self, !self.isSwitching else { return }
                self.clear()
            }
        ) {
            AssistantPanelContent(session: session, showsClose: false)
        }
    }

    private func clear() {
        session?.cancel()
        session = nil
        style = nil
    }
}

/// Question field, examples, and the engine's answer with its breakdown rows.
struct AssistantPanelContent: View {
    @Bindable var session: AssistantSession
    var showsClose: Bool

    @FocusState private var fieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Only when the reading is not obvious from the question: a follow-up, a month, or a scope.
    static func showsInterpretation(_ reply: AssistantSession.Reply) -> Bool {
        guard !reply.interpretation.isEmpty else { return false }
        let query = reply.answer.query
        return reply.isFollowUp || query.month != nil || query.tripScope != .all
    }

    private func interpretationRow(_ text: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "text.magnifyingglass")
                .font(.footnote.weight(.semibold))
                .glassAccentForeground()
                .accessibilityHidden(true)
            Text(text)
                .font(.footnote.weight(.semibold))
                .glassPrimaryInk()
                // Short text; wraps fully so large type never hides the scope.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("assistant.interpretation")
            Button {
                fieldFocused = false
                session.resetContext()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .glassSecondaryInk()
                    .glassGlyphHit()
            }
            .buttonStyle(.glassPlainHit)
            .accessibilityLabel(L10n.string("assistant.context.reset"))
            .accessibilityIdentifier("assistant.context.reset")
        }
        .accessibilityElement(children: .contain)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            questionRow
            phaseContent
        }
        .onChange(of: session.phase) { _, phase in
            // The answer must not sit under the keyboard; the field stays one tap away.
            if case .answered = phase { fieldFocused = false }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Label(L10n.string("assistant.title"), systemImage: "sparkles")
                .font(.headline)
                .glassPrimaryInk()
                .frame(maxWidth: .infinity, alignment: .leading)
            if showsClose {
                GlassToolbarCircleButton(systemName: "xmark") {
                    AssistantPanelPresenter.shared.dismiss()
                }
                .accessibilityLabel(L10n.string("assistant.close"))
                .accessibilityIdentifier("assistant.close")
            }
        }
    }

    private var questionRow: some View {
        HStack(alignment: .center, spacing: 8) {
            TextField(L10n.string(session.placeholderKey), text: $session.question, axis: .vertical)
                .lineLimit(1...3)
                .submitLabel(.search)
                .focused($fieldFocused)
                .onSubmit { session.ask() }
                .writingToolsDisabledIfAvailable()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .glassInputField(cornerRadius: 12)
                .accessibilityIdentifier("assistant.question")
            Button(L10n.string("assistant.ask")) {
                fieldFocused = false
                session.ask()
            }
            .milehoundCompactProminentButton()
            .disabled(session.trimmedQuestion.isEmpty || session.phase == .loading)
            .accessibilityIdentifier("assistant.ask")
        }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch session.phase {
        case .idle:
            examples
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("assistant.loading")
        case .answered(let reply):
            answer(reply)
        case .notUnderstood:
            GlassNoticeCallout(
                systemImage: "questionmark.bubble",
                title: L10n.string("assistant.not_understood.title"),
                message: L10n.string("assistant.not_understood.message"),
                tone: .info
            )
            .accessibilityIdentifier("assistant.notUnderstood")
            examples
        case .locked:
            GlassNoticeCallout(systemImage: "lock.fill", title: L10n.string("intent.locked"), tone: .info)
                .accessibilityIdentifier("assistant.locked")
        }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(AssistantSession.exampleKeys, id: \.self) { key in
                let text = L10n.string(key)
                Button(text) {
                    fieldFocused = false
                    session.ask(text)
                }
                .milehoundGlassButton()
                .accessibilityIdentifier("assistant.example")
            }
        }
    }

    private func answer(_ reply: AssistantSession.Reply) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if Self.showsInterpretation(reply) {
                interpretationRow(reply.interpretation)
                    .transition(reduceMotion ? .identity : .opacity)
            }
            QueryAnswerSnippetView(sentence: reply.sentence, answer: reply.answer)
                .glassNestedChoice(isSelected: false)
                .accessibilityIdentifier("assistant.answer")
            if let note = reply.basisNote {
                Text(note)
                    .font(.footnote)
                    .glassSecondaryInk()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("assistant.basis")
            }
            if reply.suggestsAddingPlaces {
                VStack(alignment: .leading, spacing: 8) {
                    GlassNoticeCallout(
                        systemImage: "mappin.and.ellipse",
                        title: L10n.string("query.hint.add_home_work"),
                        tone: .info
                    )
                    Button(L10n.string("assistant.add_places")) {
                        AssistantPanelPresenter.shared.openPlaces()
                    }
                    .milehoundGlassButton()
                    .accessibilityIdentifier("assistant.addPlaces")
                }
            }
            if reply.usedModel {
                GlassIntelligenceAttribution()
            }
            Button(L10n.string("assistant.show_records")) {
                AssistantPanelPresenter.shared.openSource(AssistantSession.sourceDestination(for: reply.answer.query))
            }
            .milehoundGlassButton()
            .accessibilityIdentifier("assistant.source")
        }
    }
}

private struct AssistantPanelHostModifier: ViewModifier {
    @Bindable private var presenter = AssistantPanelPresenter.shared
    @Bindable private var tabSelection = TabSelection.shared
    @Environment(\.milehoundLayout) private var layout

    func body(content: Content) -> some View {
        content
            .overlay {
                if let session = presenter.session, let style = presenter.style, style != .bottomPanel {
                    sidePanel(session: session, style: style)
                }
            }
            .onChange(of: AssistantPanelStyle.resolve(layout)) { _, _ in
                presenter.relayout(layout)
            }
            .onChange(of: tabSelection.selectedTab) { _, _ in
                presenter.dismiss()
            }
    }

    private func sidePanel(session: AssistantSession, style: AssistantPanelStyle) -> some View {
        GeometryReader { proxy in
            let region = AssistantPanelStyle.regionWidth(for: style, containerWidth: proxy.size.width)
            let inset = AssistantPanelStyle.sideInset
            ViewThatFits(in: .vertical) {
                AssistantPanelContent(session: session, showsClose: true)
                ScrollView {
                    AssistantPanelContent(session: session, showsClose: true)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .glassCard(contentInset: 0)
            .frame(maxWidth: min(GlassTokens.paneCardMaxWidth, max(0, region - 2 * inset)))
            .frame(maxHeight: max(0, proxy.size.height - 2 * inset), alignment: .top)
            .frame(width: region)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.vertical, inset)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityIdentifier(AssistantPanelPresenter.accessibilityID)
            .accessibilityAction(.escape) { presenter.dismiss() }
        }
        .transition(.opacity)
    }
}

extension View {
    /// Root host for the Ask panel's side styles. Apply once, next to `glassMorphPanelHost()`.
    func assistantPanelHost() -> some View {
        modifier(AssistantPanelHostModifier())
    }
}

/// "Ask" entry inside a card (Stats filter card, vehicle expenses). Only while Apple Intelligence
/// may run, so the card keeps its old layout without a model; hidden while recording.
struct AssistantEntryButton: View {
    var contextVehicleID: UUID?

    @Environment(\.milehoundLayout) private var layout
    /// Optional: cards are also hosted where the recording service is not injected (previews, widgets, tests).
    @Environment(TripRecordingService.self) private var recordingService: TripRecordingService?
    @Bindable private var gate = IntelligenceGate.shared

    static func isVisible(canGenerate: Bool, recording: Bool) -> Bool {
        canGenerate && !recording
    }

    private var isRecording: Bool {
        recordingService?.state.isActiveSession ?? TripRecordingService.sessionIsActive
    }

    var body: some View {
        if Self.isVisible(canGenerate: gate.canGenerate, recording: isRecording) {
            Button {
                AssistantPanelPresenter.shared.present(contextVehicleID: contextVehicleID, layout: layout)
            } label: {
                Label(L10n.string("assistant.entry"), systemImage: "sparkles")
            }
            .milehoundCompactProminentButton()
            .accessibilityIdentifier("assistant.entry")
        }
    }
}
