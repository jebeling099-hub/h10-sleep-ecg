import SwiftUI
import UIKit

/// Reusable one-click Gemini analysis + multi-turn follow-up chat sheet
/// for Sleep Reports, Rhythm Events, Activities, and Multi-Night Trends.
struct AIAnalysisSheet: View {
    @Environment(\.dismiss) private var dismiss

    let context: AIAnalysisContext
    var onSaveAnalysis: ((String) -> Void)? = nil

    @State private var hasAPIKey: Bool = KeychainHelper.hasGeminiAPIKey
    @State private var inlineAPIKey: String = ""
    @State private var selectedModelID: String = GeminiModelStore.selectedModelID
    @State private var usedFallbackModel: Bool = false
    @State private var loadedFromSaved: Bool = false

    @State private var messages: [AIChatMessage] = []
    @State private var inputText: String = ""
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var copiedToast: Bool = false
    @State private var didStartInitial: Bool = false
    @State private var activeTask: Task<Void, Never>?
    @State private var activeRequestID: UUID = UUID()
    @FocusState private var isComposerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !hasAPIKey {
                    apiKeySetupView
                } else {
                    chatScrollView
                    Divider()
                    inputBar
                }
            }
            .background(AppTheme.screenBackground)
            .navigationTitle(context.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
                if hasAPIKey {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let lastModelReply = messages.last(where: { $0.role == .model }) {
                            Button {
                                UIPasteboard.general.string = lastModelReply.text
                                copiedToast = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    copiedToast = false
                                }
                            } label: {
                                Image(systemName: copiedToast ? "checkmark" : "doc.on.doc")
                            }
                            .accessibilityLabel("Analyse kopieren")
                        }

                        Button {
                            restartAnalysis()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(isLoading)
                        .accessibilityLabel("Neu analysieren")
                    }
                }
            }
            .task {
                if !didStartInitial {
                    didStartInitial = true
                    if let saved = context.savedAnalysis, !saved.isEmpty {
                        loadedFromSaved = true
                        messages = [
                            AIChatMessage(role: .user, text: context.initialPrompt),
                            AIChatMessage(role: .model, text: saved, timestamp: context.savedAnalysisDate ?? Date())
                        ]
                    } else if hasAPIKey {
                        await runInitialAnalysis()
                    }
                }
            }
            .onDisappear {
                activeTask?.cancel()
                activeTask = nil
                activeRequestID = UUID()
                isLoading = false
            }
        }
    }

    // MARK: - Inline Key Setup (if user hasn't configured Keychain yet)

    private var apiKeySetupView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.title)
                        .foregroundStyle(.indigo)
                        .frame(width: 48, height: 48)
                        .background(Color.indigo.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Gemini API verbinden")
                            .font(.headline)
                        Text("Kostenloser Free-Tier · Sicher in der iOS Keychain")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Für die direkte KI-Analyse in der App brauchst du einen kostenlosen API-Key aus Google AI Studio. Dein Key wird ausschließlich lokal verschlüsselt in der iOS Keychain gespeichert und landet niemals in GitHub.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let geminiURL = AppExternalLinks.geminiAPIKeyURL {
                    Link(destination: geminiURL) {
                        Label("Kostenlosen API-Key in Google AI Studio erstellen", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.bordered)
                    .tint(.indigo)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Gemini API-Key")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    SecureField("AIza…", text: $inlineAPIKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                }

                Button {
                    let trimmed = inlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if KeychainHelper.saveGeminiAPIKey(trimmed) {
                        inlineAPIKey = ""
                        hasAPIKey = true
                        didStartInitial = true
                        if let saved = context.savedAnalysis, !saved.isEmpty {
                            loadedFromSaved = true
                            messages = [
                                AIChatMessage(role: .user, text: context.initialPrompt),
                                AIChatMessage(role: .model, text: saved, timestamp: context.savedAnalysisDate ?? Date())
                            ]
                        } else {
                            activeTask?.cancel()
                            activeTask = Task { await runInitialAnalysis() }
                        }
                    }
                } label: {
                    Label("Sicher speichern & Analyse starten", systemImage: "lock.shield.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .disabled(inlineAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
        }
    }

    // MARK: - Chat Content

    private var chatScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    headerBanner

                    ForEach(visibleMessages) { msg in
                        messageBubble(msg)
                            .id(msg.id)
                    }

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Gemini analysiert deine Daten…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                        .id("loading-indicator")
                    }

                    if let err = errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Analyse fehlgeschlagen", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Erneut versuchen") {
                                retryLastTurn()
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
                    }

                    if !isLoading && visibleMessages.contains(where: { $0.role == .model }) {
                        quickQuestionsBar
                    }

                    Text("KI-Einordnung auf Basis deiner Polar-H10-Daten — kein Ersatz für ärztliche Diagnostik.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                        .id("bottom-anchor")
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
            .onChange(of: isLoading) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("bottom-anchor", anchor: .bottom)
                }
            }
        }
    }

    private var visibleMessages: [AIChatMessage] {
        // Hide only the synthetic initial system-like user prompt; show AI report + all follow-ups
        guard let first = messages.first,
              first.role == .user,
              first.text == context.initialPrompt else {
            return messages
        }
        return Array(messages.dropFirst())
    }

    private var headerBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.subtitle)
                        .font(.subheadline.weight(.semibold))
                    if loadedFromSaved {
                        let dateStr = context.savedAnalysisDate.map { AppFormatters.shortDateTime($0) } ?? "gespeichert"
                        Text("Gespeicherte Analyse (\(dateStr)) · ↻ für neue Analyse")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        let fb = usedFallbackModel ? " (Auto-Fallback)" : ""
                        Menu {
                            ForEach(GeminiModelStore.availableModels) { option in
                                Button {
                                    GeminiModelStore.selectedModelID = option.id
                                    selectedModelID = option.id
                                    usedFallbackModel = false
                                } label: {
                                    if GeminiModelStore.normalizeModelID(selectedModelID) == option.id {
                                        Label(option.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(option.displayName)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("Modell: \(GeminiModelStore.displayName(for: selectedModelID))\(fb)")
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .font(.caption2)
                            .foregroundStyle(.indigo)
                        }
                    }
                }
                Spacer()
                if context.imagePNGData != nil {
                    Label("EKG-Bild", systemImage: "photo")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.indigo.opacity(0.14), in: Capsule())
                        .foregroundStyle(.indigo)
                }
            }

            if let png = context.imagePNGData, let uiImg = UIImage(data: png) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(12)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
    }

    private func messageBubble(_ msg: AIChatMessage) -> some View {
        let isUser = msg.role == .user
        return HStack {
            if isUser { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 6) {
                if !isUser {
                    Label("Gemini", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.indigo)
                }
                markdownText(msg.text)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .textSelection(.enabled)
            }
            .padding(16)
            .background(
                isUser ? Color.indigo : AppTheme.cardBackground,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .foregroundStyle(isUser ? .white : .primary)
            if !isUser { Spacer(minLength: 12) }
        }
    }

    @ViewBuilder
    private func markdownText(_ raw: String) -> some View {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
        } else {
            Text(raw)
        }
    }

    private var quickQuestionsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Schnell-Rückfragen")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(context.quickQuestions, id: \.self) { question in
                        Button {
                            sendFollowUp(question)
                        } label: {
                            Text(question)
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color.indigo.opacity(0.14), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Bottom Chat Input Bar

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField("Rückfrage zu diesen Daten stellen…", text: $inputText, axis: .vertical)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            Button {
                let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                isComposerFocused = false
                inputText = ""
                sendFollowUp(text)
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(
                        inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading
                            ? Color.secondary.opacity(0.4)
                            : Color.indigo
                    )
            }
            .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(.systemBackground))
    }

    // MARK: - Actions

    private func runInitialAnalysis() async {
        selectedModelID = GeminiModelStore.selectedModelID
        usedFallbackModel = false
        loadedFromSaved = false
        messages = [AIChatMessage(role: .user, text: context.initialPrompt)]
        await fetchReply(saveAsPrimary: true)
    }

    private func restartAnalysis() {
        guard !isLoading else { return }
        isLoading = true
        activeTask?.cancel()
        activeTask = Task { await runInitialAnalysis() }
    }

    private func sendFollowUp(_ text: String) {
        guard !isLoading else { return }
        isLoading = true
        loadedFromSaved = false
        // Replace trailing unanswered user turn after an error so we never send [user, user]
        if errorMessage != nil, messages.last?.role == .user {
            messages.removeLast()
        }
        messages.append(AIChatMessage(role: .user, text: text))
        activeTask?.cancel()
        activeTask = Task { await fetchReply(saveAsPrimary: false) }
    }

    private func retryLastTurn() {
        guard !isLoading else { return }
        isLoading = true
        activeTask?.cancel()
        if messages.isEmpty {
            activeTask = Task { await runInitialAnalysis() }
        } else {
            activeTask = Task { await fetchReply(saveAsPrimary: messages.count == 1) }
        }
    }

    private func fetchReply(saveAsPrimary: Bool) async {
        let requestID = UUID()
        activeRequestID = requestID
        isLoading = true
        errorMessage = nil
        do {
            let reply = try await GeminiAPIClient.sendChat(
                contextSummary: context.dataSummary,
                messages: messages,
                modelID: selectedModelID,
                imagePNGData: context.imagePNGData
            )
            guard !Task.isCancelled, activeRequestID == requestID else { return }
            selectedModelID = reply.usedModelID
            usedFallbackModel = reply.usedFallback
            let parsed = AIMemoryParser.parse(reply: reply.text)
            let displayText = parsed.cleanedText.isEmpty ? reply.text : parsed.cleanedText
            for fact in parsed.extractedFacts {
                AIMemoryStore.shared.add(fact, category: .health)
            }
            messages.append(AIChatMessage(role: .model, text: displayText))
            if saveAsPrimary {
                onSaveAnalysis?(displayText)
            }
        } catch is CancellationError {
            return
        } catch {
            guard activeRequestID == requestID else { return }
            errorMessage = error.localizedDescription
        }
        if activeRequestID == requestID {
            isLoading = false
        }
    }
}
