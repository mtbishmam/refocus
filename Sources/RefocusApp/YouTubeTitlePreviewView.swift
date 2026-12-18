import SwiftUI
import RefocusCore

struct YouTubeTitlePreviewView: View {
    @EnvironmentObject private var model: AppModel
    @State private var title = ""
    @State private var isBusy = false
    @State private var status: String?
    @State private var result: YouTubeTitlePreview.Result?

    var body: some View {
        Section("YouTube title test") {
            Text("Paste a video title, or capture one from your active browser tab (requires macOS Automation). Capture gives you five seconds to switch to YouTube. Only the title is sent to OpenAI, and only when you press Test Title. The test never closes a tab.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("YouTube video title", text: $title)
                .disabled(isBusy)
                .onChange(of: title) { result = nil }
            HStack {
                Button("Capture in 5 Seconds", action: capture)
                Button("Test Title", action: classify)
                    .disabled(!model.openAIKeyConfigured || YouTubeTitlePreview.normalizedTitle(title) == nil)
            }
            .disabled(isBusy)
            if !model.openAIKeyConfigured {
                Text("Add your OpenAI API key in ReFocus AI settings to run the test.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            if let result {
                Text(verdictLabel(result.verdict)).font(.subheadline.weight(.semibold))
                if let usage = result.usage {
                    Text("\(usage.totalTokens) tokens · \(usage.inputTokens) input · \(usage.outputTokens) output")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func capture() {
        isBusy = true
        result = nil
        status = "Switch to a YouTube video now."
        Task {
            defer { isBusy = false }
            do {
                try await Task.sleep(for: .seconds(5))
                title = try await model.captureYouTubeTitleForPreview()
                status = "Captured locally. Review the title before sending."
            } catch {
                status = error.localizedDescription
            }
        }
    }

    private func classify() {
        guard let input = YouTubeTitlePreview.normalizedTitle(title) else { return }
        isBusy = true
        result = nil
        status = "Checking title…"
        Task {
            defer { isBusy = false }
            do {
                result = try await model.previewYouTubeTitle(input)
                status = nil
            } catch {
                status = error.localizedDescription
            }
        }
    }

    private func verdictLabel(_ verdict: YouTubeTitlePreview.Verdict) -> String {
        switch verdict {
        case .productive: "Productive · No entertainment prompt"
        case .distracting: "Distracting · Would offer entertainment"
        case .unsure: "Not enough evidence · No entertainment prompt"
        }
    }
}
