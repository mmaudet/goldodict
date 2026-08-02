import AppKit
import GoldodictCore
import SwiftUI

/// Panneau déroulé par l'icône de la barre des menus.
///
/// Il répond à trois questions, dans cet ordre : l'application est-elle prête,
/// comment lancer une dictée, et où est passé ce que je viens de dicter. Tout le
/// reste — lexique, profils, seuils — vit dans les réglages, où l'on va rarement.
struct MenuPanel: View {

    let controller: DictationController
    let host: MenuBarController

    private static let width: CGFloat = 380

    @State private var anticipatedProfile: (name: String, application: String?)?

    /// Filtre de l'historique. Vide au repos, il ne coûte rien : la recherche rend
    /// alors la liste entière.
    @State private var historyQuery = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            failure
            permissions
            actions
            dossier
            history
            styleLearning
            footer
        }
        .frame(width: Self.width)
        // Le panneau reste en mémoire d'une ouverture à l'autre : sans ce rappel,
        // l'application relevée par `host` resterait celle de la fois précédente.
        .onAppear {
            anticipatedProfile = host.anticipatedProfile
            controller.refreshDossiers()
        }
    }

    // MARK: - En-tête

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            // La marque passe en tête de panneau, en retrait : elle n'a aucune valeur
            // d'information et n'a donc plus à disputer la largeur au libellé d'état.
            Text("Goldodict")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)

            stateCard
                .padding(.horizontal, 10)
        }
        .padding(.top, 9)
        .padding(.bottom, 12)
    }

    /// L'état tient dans une carte qui prend la couleur du moment. Le panneau s'ouvre
    /// le plus souvent pour vérifier où l'on en est, et une pastille de huit points
    /// répond trop discrètement à cette question.
    private var stateCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Alignement en haut, et non centré : sur un libellé de deux lignes, une
            // pastille centrée verticalement flotterait entre les deux.
            HStack(alignment: .top, spacing: 7) {
                Circle()
                    .fill(stateTint)
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)
                Text(controller.state.label)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 6)
                // Le même raccourci lance et arrête : il vaut donc pour tous les états,
                // et non pour le seul bouton de lancement où il figurait.
                Text(controller.triggerDisplayString)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 4))
            }
            // Le profil que la prochaine dictée va cibler, utile seulement avant de
            // parler : une fois lancée, la dictée porte déjà le profil arrêté au clic.
            if controller.state == .idle, let anticipatedProfile {
                Text(profileLine(anticipatedProfile))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 15)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(stateTint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(stateTint.opacity(0.28), lineWidth: 0.5)
        )
    }

    private func profileLine(_ profile: (name: String, application: String?)) -> String {
        guard let application = profile.application, !application.isEmpty else {
            return "Profil \(profile.name)"
        }
        return "Profil \(profile.name) · \(application)"
    }

    private var stateTint: Color {
        switch controller.state {
        case .idle: return .green
        case .recording: return .red
        case .transcribing, .correcting, .injecting: return .accentColor
        case .inserted(let insertion): return insertion.note == nil ? .green : .orange
        case .failed: return .orange
        }
    }

    // MARK: - Dernier échec

    /// Contrairement aux bandeaux d'autorisation, celui-ci n'est pas permanent : il
    /// rapporte un événement daté, pas un état de fait, et se referme donc de deux
    /// façons — une nouvelle dictée qui réussit, ou l'utilisateur qui l'écarte.
    @ViewBuilder
    private var failure: some View {
        if let message = controller.lastFailure {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Réessayer", action: host.dictate)
                        .buttonStyle(.link)
                        .font(.system(size: 11, weight: .medium))
                    Button(action: controller.dismissFailure) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    // MARK: - Autorisations

    /// Le refus de l'Accessibilité est le seul défaut que l'application ne peut pas
    /// signaler au moment où il compte : le texte est copié, rien n'est collé, et
    /// l'utilisateur croit avoir mal dicté. Le bandeau reste donc en permanence.
    @ViewBuilder
    private var permissions: some View {
        if !controller.microphoneGranted {
            Banner(
                symbol: "mic.slash.fill",
                message: "Micro refusé. Aucune dictée n'est possible.",
                action: "Ouvrir",
                perform: host.openMicrophoneSettings
            )
        }
        if !controller.accessibilityGranted {
            Banner(
                symbol: "exclamationmark.triangle.fill",
                message: "Accessibilité refusée. Le texte est copié, pas collé.",
                action: "Ouvrir",
                perform: host.openAccessibilitySettings
            )
        }
        if !controller.hotkeyArmed {
            Banner(
                symbol: "keyboard.badge.ellipsis",
                message: "Surveillance de l'entrée refusée. Le raccourci ne répond pas.",
                action: "Ouvrir",
                perform: host.openInputMonitoringSettings
            )
        }
    }

    // MARK: - Dictée et moteur

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Dicter et importer sont deux sources d'entrée pour un même traitement.
            // L'import a donc sa place ici, en secondaire, et non dans le pied parmi
            // les utilitaires où il était rangé à son arrivée.
            VStack(spacing: 7) {
                Button(action: host.dictate) {
                    HStack(spacing: 8) {
                        Image(systemName: controller.state.isRecording ? "stop.fill" : "mic.fill")
                        Text(controller.state.isRecording ? "Arrêter la dictée" : "Dicter maintenant")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(controller.state.isRecording ? .red : .accentColor)
                .disabled(controller.state.isBusy && !controller.state.isRecording)

                Button(action: host.importAudioFile) {
                    HStack(spacing: 8) {
                        Image(systemName: "waveform.badge.plus")
                        Text("Importer un fichier audio…")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(controller.isOccupied)

                Button(action: host.openArchitect) {
                    HStack(spacing: 8) {
                        Image(systemName: "doc.text.below.ecg")
                        Text("Dicter un document long…")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(controller.isOccupied)
            }

            // Seule preuve, pour qui a rouvert le panneau en cours de dictée, que le
            // micro entend — même lecture que la pastille flottante.
            if controller.state.isRecording {
                MenuLevelMeter(level: { controller.currentLevel })
            }

            // Étiquettes réduites au nom de famille du moteur. Le panneau fait 380
            // points, marges déduites il en reste 352, et « Whisper (large-v3-turbo) »
            // en consommait déjà la moitié à lui seul : à trois moteurs, le contrôle
            // segmenté déborde et emporte la mise en page du panneau avec lui. Le
            // modèle exact se lit sur la ligne du dessous, où il ne contraint rien.
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Moteur")
                        .font(.system(size: 12))
                    Picker("", selection: engineSelection) {
                        Text("Apple").tag("apple")
                        Text("Whisper").tag("whisper-mlx")
                        Text("Parakeet").tag("parakeet-mlx")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(controller.state.isBusy)
                }

                Text(controller.currentEngineDisplayName)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }

    private var engineSelection: Binding<String> {
        Binding(
            get: { controller.currentEngineIdentifier },
            set: { controller.selectEngine(identifier: $0) }
        )
    }

    // MARK: - Dossier actif (pont Goldocab)

    /// La section n'apparaît que si Goldocab a des dossiers ouverts : sans base,
    /// Goldodict reste une app de dictée ordinaire, sans case vide qui interroge.
    @ViewBuilder
    private var dossier: some View {
        if !controller.availableDossiers.isEmpty {
            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("DOSSIER")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Picker("", selection: dossierSelection) {
                    Text("Aucun dossier").tag(Int64?.none)
                    ForEach(controller.availableDossiers) { dossier in
                        Text("\(dossier.code) · \(dossier.titre)")
                            .lineLimit(1)
                            .tag(Int64?.some(dossier.id))
                    }
                }
                .labelsHidden()

                Toggle(isOn: Binding(
                    get: { controller.preferences.dossierAutoDetect },
                    set: { controller.preferences.dossierAutoDetect = $0 }
                )) {
                    Text("Suivre le document au premier plan")
                        .font(.system(size: 11))
                }
                .toggleStyle(.checkbox)
                .help("Bascule sur le dossier dont le code (26-XXX) figure dans le titre de la fenêtre")

                if let active = controller.activeDossier {
                    HStack(spacing: 6) {
                        Image(systemName: "text.book.closed")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text("\(active.terms.count) termes transmis aux moteurs")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    if controller.dossierSessionSeconds >= 1 {
                        Button {
                            controller.imputeDossierSession()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "clock.badge.checkmark")
                                Text("Imputer \(imputedMinutes) min au \(active.code)")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var dossierSelection: Binding<Int64?> {
        Binding(
            get: { controller.activeDossier?.id },
            set: { id in
                controller.selectDossier(controller.availableDossiers.first { $0.id == id })
            }
        )
    }

    /// Même arrondi que l'écriture déposée : à la minute supérieure, jamais zéro.
    private var imputedMinutes: Int {
        max(1, Int((controller.dossierSessionSeconds / 60).rounded(.up)))
    }

    // MARK: - Historique

    /// Lignes montrées au repos, et sous recherche.
    private static let restingRows = 5
    private static let searchRows = 12

    /// L'invite du panneau vide dit la vérité du moment : elle ne peut pas promettre
    /// que tout disparaîtra à la fermeture quand l'utilisateur a demandé le contraire.
    private var emptyHistoryHint: String {
        controller.preferences.historyPersisted
            ? "Rien encore. Le texte dicté restera ici, et d'une session à l'autre."
            : "Rien encore. Le texte dicté restera ici jusqu'à la fermeture."
    }

    @ViewBuilder
    private var history: some View {
        Divider()

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("DERNIÈRES DICTÉES")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Spacer()
                if !controller.history.isEmpty {
                    Button("Reprendre…") { host.reviewLastDictation() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help("Corriger la dernière dictée pour que Goldodict apprenne")
                    Button("Effacer") { controller.clearHistory() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            // Le champ n'apparaît que lorsqu'il y a de quoi chercher : sous cinq
            // lignes, tout est déjà à l'écran et il ne serait qu'un encombrement.
            if controller.history.count > Self.restingRows {
                TextField("Rechercher dans les dictées…", text: $historyQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
            }

            if controller.history.isEmpty {
                Text(emptyHistoryHint)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            } else {
                // Cinq lignes au repos : au-delà, le panneau dépasse la moitié de
                // l'écran. Une recherche en montre davantage, puisqu'on est venu
                // chercher quelque chose de précis.
                let matches = controller.historyStore.matching(historyQuery)
                if matches.isEmpty {
                    Text("Aucune dictée ne contient ce texte.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                } else {
                    ForEach(matches.prefix(historyQuery.isEmpty ? Self.restingRows : Self.searchRows)) { entry in
                        HistoryRow(entry: entry)
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
        .padding(.bottom, 8)
    }

    // MARK: - Style appris

    /// Une seule proposition à la fois : le panneau propose, les réglages listent.
    @ViewBuilder
    private var styleLearning: some View {
        if let proposal = controller.styleProposals.first {
            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("STYLE APPRIS")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)

                Text("« \(proposal.before) » → « \(proposal.after) »")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(2)

                Text("\(proposal.occurrences) fois · profil \(proposal.profileName) · \(proposal.kind == .lexicon ? "lexique" : "règle de style")")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("Adopter") { controller.acceptStyleProposal(proposal, as: proposal.kind) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .keyboardShortcut(.return, modifiers: [])
                    Button("Ignorer") { controller.dismissStyleProposal(proposal) }
                        .controlSize(.small)
                        .keyboardShortcut(.escape, modifiers: [])
                    Spacer()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Pied

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 0) {
                FooterButton(title: "Réglages…", symbol: "gearshape", perform: host.openSettings)
                Spacer()
                FooterButton(title: "Quitter", symbol: "power", perform: host.quit)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }
}

/// Bandeau d'alerte, réservé à ce qui empêche l'application de fonctionner.
private struct Banner: View {
    let symbol: String
    let message: String
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action, action: perform)
                .buttonStyle(.link)
                .font(.system(size: 11, weight: .medium))
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }
}

/// Une dictée passée. Un clic la remet dans le presse-papiers : c'est le seul geste
/// utile ici, la dictée étant déjà partie dans le document.
private struct HistoryRow: View {
    let entry: DictationController.Dictation

    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        Button(action: copy) {
            HStack(alignment: .top, spacing: 8) {
                Text(entry.label(relativeTo: Date()))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                Text(entry.text)
                    .font(.system(size: 12))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .opacity(copied || hovering ? 1 : 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(hovering ? Color.primary.opacity(0.07) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entry.text, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}

/// Vumètre compact du panneau. Même calcul que la pastille flottante
/// (`AudioLevel.normalized`/`smoothed`, dans `GoldodictCore`), mais indépendant d'elle :
/// le panneau peut rester ouvert pendant une dictée sans dépendre de la pastille.
struct MenuLevelMeter: View {
    let level: () -> Float

    private static let barCount = 5

    @State private var bars: [Float] = Array(repeating: 0, count: MenuLevelMeter.barCount)
    @State private var ticker: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, value in
                Capsule()
                    .fill(Color.red.opacity(0.35 + Double(value) * 0.65))
                    .frame(width: 3, height: 4 + CGFloat(value) * 14)
            }
        }
        .frame(height: 18)
        .animation(.linear(duration: 0.08), value: bars)
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    private func start() {
        ticker = Task {
            var smoothed: Float = 0
            while !Task.isCancelled {
                smoothed = AudioLevel.smoothed(previous: smoothed, target: AudioLevel.normalized(rms: level()))
                bars.removeFirst()
                bars.append(smoothed)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func stop() {
        ticker?.cancel()
        ticker = nil
    }
}

private struct FooterButton: View {
    let title: String
    let symbol: String
    let perform: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(hovering ? Color.primary.opacity(0.07) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
