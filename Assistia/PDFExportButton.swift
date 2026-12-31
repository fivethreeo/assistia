import SwiftUI
import UniformTypeIdentifiers

private struct RosterPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct PDFExportButton: View {
    @Environment(Store.self) private var store
    @State private var document: RosterPDF?
    @State private var filename = ""
    @State private var exporting = false
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        Menu {
            Button("Eksporter \(store.official ? "offisiell turnus" : "arbeidsplan") · 6 uker fra \(Days.label(store.week, "d. MMM"))") {
                guard let session = store.shared else { return }
                let week = store.week
                let official = store.official
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        let data = try await session.pdf(week: week, official: official)
                        guard store.shared?.token == session.token else { return }
                        filename = (official ? "Offisiell-turnus-" : "Arbeidsplan-") + Days.label(week, "yyyy-MM-dd")
                        document = RosterPDF(data: data)
                        exporting = true
                    } catch { self.error = error.localizedDescription }
                }
            }
        } label: {
            if loading { ProgressView() }
            else { Label("Eksporter PDF", systemImage: "square.and.arrow.up") }
        }
        .disabled(loading)
        .fileExporter(isPresented: $exporting, document: document, contentType: .pdf, defaultFilename: filename) { result in
            document = nil
            if case .failure(let failure) = result { error = failure.localizedDescription }
        }
        .alert("PDF-eksport", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }
}
