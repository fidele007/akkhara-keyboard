//
//  CustomMappingsView.swift
//  AkkharaKeyboard
//
//  User-defined romanisation → Khmer pairs (the Android CustomMapping +
//  RomanDialog feature). Stored in the App Group so the keyboard extension
//  feeds them into its correction trees on next launch.
//

import SwiftUI
import UniformTypeIdentifiers

struct CustomMappingsView: View {
    @State private var mappings = SharedStore.customMappings
    @State private var khmerText = ""
    @State private var romanText = ""
    @State private var exportURL: URL?
    @State private var isImporting = false
    @State private var importError: String?
    /// The mapping loaded into the form for editing (nil when adding).
    @State private var editing: CustomMapping?

    /// Khmer field: Khmer block scalars only (plus ? ! and zero-width space),
    /// matching the Android RomanDialog validation.
    private static func isValidKhmer(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy {
            (0x1780...0x17FF).contains($0.value) || $0 == "?" || $0 == "!" || $0.value == 0x200B
        }
    }

    /// Roman field: ASCII letters only.
    private static func isValidRoman(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isLetter }
    }

    private var khmerValid: Bool { Self.isValidKhmer(khmerText) }
    private var romanValid: Bool { Self.isValidRoman(romanText) }

    private var isDuplicate: Bool {
        let roman = romanText.lowercased()
        return mappings.contains { $0 != editing && $0.khmer == khmerText && $0.roman == roman }
    }

    var body: some View {
        List {
            Section {
                TextField("ពាក្យខ្មែរ (Khmer word)", text: $khmerText)
                TextField("Romanization (e.g. songsa)", text: $romanText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    saveMapping()
                } label: {
                    if editing == nil {
                        Label("Add mapping", systemImage: "plus.circle.fill")
                    } else {
                        Label("Save changes", systemImage: "checkmark.circle.fill")
                    }
                }
                .disabled(!khmerValid || !romanValid || isDuplicate)
                if editing != nil {
                    Button("Cancel", role: .cancel, action: clearForm)
                }
            } header: {
                Text(editing == nil ? "New mapping" : "Edit mapping")
            } footer: {
                Text("Type the romanization on the English keyboard to get the Khmer word as a suggestion. Changes apply the next time the keyboard opens.")
            }

            if !mappings.isEmpty {
                Section("My mappings") {
                    ForEach(mappings.reversed()) { mapping in
                        Button {
                            editing = mapping
                            khmerText = mapping.khmer
                            romanText = mapping.roman
                        } label: {
                            HStack {
                                Text(mapping.khmer)
                                Spacer()
                                Text(mapping.roman)
                                    .foregroundStyle(.secondary)
                                    .font(.callout.monospaced())
                            }
                        }
                        .tint(.primary)
                        .listRowBackground(mapping == editing ? Color.accentColor.opacity(0.15) : nil)
                    }
                    .onDelete(perform: deleteReversed)
                }
            }
        }
        .navigationTitle("Custom Dictionary")
        .toolbar {
            Button {
                isImporting = true
            } label: {
                Label("Import from file", systemImage: "square.and.arrow.down")
            }
            if !mappings.isEmpty {
                Button {
                    exportMappings()
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            importMappings(result)
        }
        .alert("Couldn’t import dictionary", isPresented: Binding(get: { importError != nil },
                                                                 set: { if !$0 { importError = nil } })) {
        } message: {
            Text(importError ?? "")
        }
        .sheet(isPresented: Binding(get: { exportURL != nil }, set: { if !$0 { exportURL = nil } })) {
            if let exportURL {
                ActivityView(url: exportURL) { self.exportURL = nil }
            }
        }
    }

    /// Adds a new mapping, or replaces the one being edited in place.
    private func saveMapping() {
        let mapping = CustomMapping(khmer: khmerText, roman: romanText.lowercased())
        if let editing, let index = mappings.firstIndex(of: editing) {
            mappings[index] = mapping
        } else {
            mappings.append(mapping)
        }
        SharedStore.customMappings = mappings
        clearForm()
    }

    private func clearForm() {
        editing = nil
        khmerText = ""
        romanText = ""
    }

    /// Writes the mappings (oldest first) as JSON for the share sheet.
    private func exportMappings() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("custom-dictionary.json")
        guard let data = try? encoder.encode(mappings), (try? data.write(to: url, options: .atomic)) != nil else { return }
        exportURL = url
    }

    /// Adds the valid, new pairs from an exported file; existing ones are kept.
    private func importMappings(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let imported = try JSONDecoder().decode([CustomMapping].self, from: Data(contentsOf: url))
            for mapping in imported {
                let mapping = CustomMapping(khmer: mapping.khmer, roman: mapping.roman.lowercased())
                if Self.isValidKhmer(mapping.khmer), Self.isValidRoman(mapping.roman), !mappings.contains(mapping) {
                    mappings.append(mapping)
                }
            }
            SharedStore.customMappings = mappings
        } catch {
            importError = error.localizedDescription
        }
    }

    /// The list displays newest-first, so delete offsets must be flipped back.
    private func deleteReversed(at offsets: IndexSet) {
        let count = mappings.count
        let original = IndexSet(offsets.map { count - 1 - $0 })
        if let editing, original.contains(where: { mappings[$0] == editing }) { clearForm() }
        mappings.remove(atOffsets: original)
        SharedStore.customMappings = mappings
    }
}

#Preview {
    NavigationStack {
        CustomMappingsView()
    }
}
