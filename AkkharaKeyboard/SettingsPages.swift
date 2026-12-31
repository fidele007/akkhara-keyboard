//
//  SettingsPages.swift
//  AkkharaKeyboard
//
//  The container app's settings, one page per group, opened from the home
//  screen like the rows of iOS's own Settings app.
//

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct FontSettingsView: View {
    @State private var keyboardFont =
        KeyboardFont(rawValue: SharedStore.keyboardFontRaw) ?? .system

    var body: some View {
        List {
            Section {
                Picker("Khmer font", selection: $keyboardFont) {
                    ForEach(KeyboardFont.allCases, id: \.self) { font in
                        Text(font.displayName).tag(font)
                    }
                }
                .onChange(of: keyboardFont) { value in
                    SharedStore.keyboardFontRaw = value.rawValue
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Preview")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(verbatim: "ជាតិ សាសនា ព្រះមហាក្សត្រ")
                        .font(Font(keyboardFont.font(for: "ភាសាខ្មែរ", size: 24)))
                }
                .padding(.vertical, 2)
            } footer: {
                Text("Applies to Khmer letters on the keys and in suggestions; text you type keeps each app's font. Changes apply the next time the keyboard opens.")
            }
        }
        .navigationTitle("Font")
    }
}

/// The keyboard's look: a live preview (over the photo, if there is one), ready-made
/// themes, and a colour for the keys and for the background, which is a colour or a
/// photo. Stored in the App Group; the keyboard repaints the next time it opens.
struct ThemeView: View {
    @State private var keys = SharedStore.themeKeyColor
    @State private var plate = SharedStore.plateColor
    @State private var hasPhoto = SharedStore.backgroundImageColor != nil
    @State private var photo: UIImage?
    @State private var plate2 = SharedStore.plateColor2
    @State private var style = SharedStore.keyStyle
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showPhotoPicker = false
    private static let presets = [0xFFFFFF, 0xF2C94C, 0xF2994A, 0xEB5757, 0xBB6BD9, 0x2F80ED, 0x27AE60, 0x333333]
    private static let systemKeys = 0xFFFFFF, systemPlate = 0xDFDFE5

    static func color(_ value: Int) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
    private static func rgb(_ color: Color) -> Int {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return Int((red * 255).rounded()) << 16 | Int((green * 255).rounded()) << 8 | Int((blue * 255).rounded())
    }
    private static func textColor(on value: Int) -> Color {
        let luminance = 0.299 * Double((value >> 16) & 0xFF) + 0.587 * Double((value >> 8) & 0xFF) + 0.114 * Double(value & 0xFF)
        return luminance > 150 ? .black : .white
    }

    private func picker(_ value: Int?, fallback: Int, set: @escaping (Int?) -> Void) -> Binding<Color> {
        Binding(get: { Self.color(value ?? fallback) }, set: { set(Self.rgb($0)) })
    }
    private func setKeys(_ value: Int?) { keys = value; SharedStore.themeKeyColor = value }
    private func setPlate(_ value: Int?) { plate = value; SharedStore.plateColor = value }
    private func setPlate2(_ value: Int?) { plate2 = value; SharedStore.plateColor2 = value }
    private func setStyle(_ value: KeyStyle) { style = value; SharedStore.keyStyle = value }
    private var styleBinding: Binding<KeyStyle> { Binding(get: { style }, set: setStyle) }

    private enum BackgroundMode { case colour, gradient, image }

    /// Background: a colour, a gradient between two, or a photo. Choosing Image with none picked opens the picker.
    private var backgroundMode: Binding<BackgroundMode> {
        Binding(get: { hasPhoto ? .image : plate2 != nil ? .gradient : .colour }, set: { mode in
            switch mode {
            case .colour: setPhoto(nil); setPlate2(nil)
            case .gradient: setPhoto(nil); if plate2 == nil { setPlate2(0x2F80ED) }
            case .image: setPlate2(nil); if !hasPhoto { showPhotoPicker = true }
            }
        })
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                    ForEach(ThemePreset.all, id: \.name) { preset in theme(preset) }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Themes")
            }
            Section {
                Picker("Style", selection: styleBinding) {
                    Text("Solid").tag(KeyStyle.solid)
                    Text("Translucent").tag(KeyStyle.translucent)
                    Text("Outline").tag(KeyStyle.outline)
                }
                .pickerStyle(.segmented)
                ColorPicker("Color", selection: picker(keys, fallback: Self.systemKeys, set: setKeys), supportsOpacity: false)
                swatches(current: keys, set: setKeys)
            } header: {
                Text("Keys")
            }
            Section {
                Picker("Background", selection: backgroundMode) {
                    Text("Color").tag(BackgroundMode.colour)
                    Text("Gradient").tag(BackgroundMode.gradient)
                    Text("Image").tag(BackgroundMode.image)
                }
                .pickerStyle(.segmented)
                if hasPhoto {
                    Button { showPhotoPicker = true } label: {
                        HStack(spacing: 12) {
                            if let photo {
                                Image(uiImage: photo).resizable().scaledToFill()
                                    .frame(width: 64, height: 48).clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Text("Change image")
                            Spacer()
                        }
                    }
                } else {
                    ColorPicker(plate2 == nil ? "Color" : "Top", selection: picker(plate, fallback: Self.systemPlate, set: setPlate), supportsOpacity: false)
                    swatches(current: plate, set: setPlate)
                    if plate2 != nil {
                        ColorPicker("Bottom", selection: picker(plate2, fallback: Self.systemPlate, set: setPlate2), supportsOpacity: false)
                        swatches(current: plate2, set: setPlate2)
                    }
                }
            } header: {
                Text("Background")
            }
            if keys != nil || plate != nil || plate2 != nil || style != .solid || hasPhoto {
                Section {
                    Button("Reset", role: .destructive) {
                        setKeys(nil); setPlate(nil); setPlate2(nil); setStyle(.solid); setPhoto(nil)
                    }
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { item in
            Task {
                guard let data = try? await item?.loadTransferable(type: Data.self) else { return }
                setPhoto(UIImage(data: data))
                pickedPhoto = nil
            }
        }
        .onAppear {
            if hasPhoto, let url = SharedStore.backgroundImageURL { photo = UIImage(contentsOfFile: url.path) }
        }
        .navigationTitle("Theme")
        .safeAreaInset(edge: .top, spacing: 0) {
            // Pinned, so the result stays in view while the colour fields and image options are scrolled to.
            VStack(spacing: 4) {
                preview.accessibilityIdentifier("themePreview")
                Text("Changes apply the next time the keyboard opens.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }

    /// What sits behind the keys: the photo, a gradient or the plate colour.
    @ViewBuilder private func backdrop(plate: Int, plate2: Int?) -> some View {
        if let plate2 {
            LinearGradient(colors: [Self.color(plate), Self.color(plate2)], startPoint: .top, endPoint: .bottom)
        } else {
            Self.color(plate)
        }
    }

    /// One key as the keyboard draws it in `style`: solid, half see-through, or only an outline.
    @ViewBuilder private func keyShape(_ key: Int?, style: KeyStyle, radius: CGFloat) -> some View {
        let color = Self.color(key ?? Self.systemKeys)
        switch style {
        case .solid: RoundedRectangle(cornerRadius: radius).fill(color)
        case .translucent: RoundedRectangle(cornerRadius: radius).fill(color.opacity(0.5))
        case .outline: RoundedRectangle(cornerRadius: radius).stroke(color.opacity(0.7), lineWidth: 1.5)
        }
    }

    /// Sample keys on the background, as the keyboard will show them.
    private var preview: some View {
        let keyValue = keys ?? Self.systemKeys, plateValue = plate ?? Self.systemPlate
        let behind = hasPhoto ? SharedStore.backgroundImageColor : plate2.map { (plateValue, $0) }.map { KeyboardTheme.mix($0.0, $0.1) }
        let onKey = style == .outline ? Self.textColor(on: behind ?? plateValue) : Self.textColor(on: keyValue)
        return HStack(spacing: 6) {
            ForEach(Array("qwerty"), id: \.self) { letter in
                Text(String(letter))
                    .font(.title3)
                    .foregroundStyle(onKey)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background { keyShape(keys, style: style, radius: 6) }
                    .shadow(color: .black.opacity(style == .solid && !hasPhoto && plate2 == nil ? 0.2 : 0), radius: 0, y: 1)
            }
        }
        .padding(.vertical, 10).padding(.horizontal, 6)
        .background {
            if hasPhoto, let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                backdrop(plate: plateValue, plate2: plate2)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    /// A ready-made pair of colours: choosing it also drops any photo.
    private func theme(_ preset: ThemePreset) -> some View {
        let chosen = !hasPhoto && keys == preset.keys && plate == preset.plate && plate2 == preset.plate2 && style == preset.style
        return Button {
            setKeys(preset.keys); setPlate(preset.plate); setPlate2(preset.plate2); setStyle(preset.style); setPhoto(nil)
        } label: {
            VStack(spacing: 4) {
                VStack(spacing: 5) {
                    ForEach(0 ..< 2, id: \.self) { _ in
                        HStack(spacing: 5) {
                            ForEach(0 ..< 4, id: \.self) { _ in
                                keyShape(preset.keys, style: preset.style, radius: 4)
                            }
                        }
                    }
                }
                .padding(10)
                .aspectRatio(1.5, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background { backdrop(plate: preset.plate ?? Self.systemPlate, plate2: preset.plate2).clipShape(RoundedRectangle(cornerRadius: 12)) }
                .overlay(RoundedRectangle(cornerRadius: 12)
                    .stroke(chosen ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: chosen ? 3 : 1.5))
                .overlay(alignment: .topTrailing) {
                    if chosen {
                        Image(systemName: "checkmark.circle.fill").font(.title3)
                            .foregroundStyle(.white, Color.accentColor).offset(x: 6, y: -6)
                    }
                }
                Text(LocalizedStringKey(preset.name)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func swatches(current: Int?, set: @escaping (Int?) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Self.presets, id: \.self) { preset in
                    Button { set(preset) } label: {
                        Circle().fill(Self.color(preset)).frame(width: 36, height: 36)
                            .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
                            .overlay(
                                Image(systemName: "checkmark").font(.footnote.bold())
                                    .foregroundStyle(preset == 0xFFFFFF ? Color.black : Color.white)
                                    .opacity(current == preset ? 1 : 0))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// Keep `image` (or none) behind the keys: shrunk to keyboard size, saved in the App
    /// Group, with its average colour so the keyboard picks text that reads over it.
    private func setPhoto(_ image: UIImage?) {
        guard let image, let url = SharedStore.backgroundImageURL else {
            if let url = SharedStore.backgroundImageURL { try? FileManager.default.removeItem(at: url) }
            SharedStore.backgroundImageColor = nil
            hasPhoto = false
            photo = nil
            return
        }
        let scale = min(1, 1200 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = small.jpegData(compressionQuality: 0.8), (try? jpeg.write(to: url, options: .atomic)) != nil else { return }
        let one = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        if let cg = one.cgImage, let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        SharedStore.backgroundImageStamp = Int(Date().timeIntervalSince1970)
        SharedStore.backgroundImageColor = Int(pixel[0]) << 16 | Int(pixel[1]) << 8 | Int(pixel[2])
        hasPhoto = true
        photo = small
    }
}

/// The Latin keyboard's letter layout, and which languages it suggests and
/// corrects in, checked ones first in the user's order (drag to reorder).
struct LatinKeyboardView: View {
    @State private var layout = SharedStore.latinLayout
    @State private var enabled = SharedStore.latinLanguages

    private var rows: [LatinLanguage] {
        enabled + LatinLanguage.allCases.filter { !enabled.contains($0) }
    }

    var body: some View {
        List {
            Section("Layout") {
                Picker("Layout", selection: $layout) {
                    ForEach(LatinLayout.allCases, id: \.self) { layout in
                        Text(verbatim: layout.name).tag(layout)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: layout) { value in
                    SharedStore.latinLayout = value
                }
            }

            Section {
                ForEach(rows, id: \.self) { language in
                    Button {
                        if let index = enabled.firstIndex(of: language) {
                            enabled.remove(at: index)
                        } else {
                            enabled.append(language)
                        }
                        SharedStore.latinLanguages = enabled
                    } label: {
                        HStack {
                            Text(verbatim: language.displayName)
                                .foregroundStyle(.primary)
                            Spacer()
                            if enabled.contains(language) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .onMove { from, to in
                    var reordered = rows
                    reordered.move(fromOffsets: from, toOffset: to)
                    enabled = reordered.filter(enabled.contains)
                    SharedStore.latinLanguages = enabled
                }
            } header: {
                Text("Languages")
            } footer: {
                Text("Suggestions, corrections and swipe typing use every checked language, favoring the one you’re typing in. Drag to choose which leads at first. With none checked, the Latin layout suggests only Khmer.")
            }
        }
        .toolbar { EditButton() }
        .navigationTitle("Latin keyboard")
    }
}

struct TypingSettingsView: View {
    @State private var autoCorrection = SharedStore.autoCorrectionEnabled
    @State private var autoCapitalization = SharedStore.autoCapitalizationEnabled
    @State private var periodShortcut = SharedStore.periodShortcutEnabled
    @State private var khanShortcut = SharedStore.khanShortcutEnabled
    @State private var smartPunctuation = SharedStore.smartPunctuationEnabled
    @State private var realWordModel = SharedStore.realWordModel
    @State private var romanEnabled = SharedStore.romanCorrectionEnabled
    @State private var repeatEnabled = SharedStore.khmerRepeatEnabled
    @State private var swipeEnabled = SharedStore.swipeEnabled
    @State private var colourfulTrail = SharedStore.colourfulSwipeTrail
    @State private var swipeAutospace = SharedStore.swipeAutospace
    @State private var dragDeleteByWord = SharedStore.dragDeleteByWord
    @State private var keyVibration = SharedStore.keyVibrationEnabled

    var body: some View {
        List {
            Section {
                Toggle("Auto-Correction", isOn: $autoCorrection)
                    .onChange(of: autoCorrection) { value in
                        SharedStore.autoCorrectionEnabled = value
                    }
                Toggle("Auto-Capitalization", isOn: $autoCapitalization)
                    .onChange(of: autoCapitalization) { value in
                        SharedStore.autoCapitalizationEnabled = value
                    }
                Toggle("“.” Shortcut", isOn: $periodShortcut)
                    .onChange(of: periodShortcut) { value in
                        SharedStore.periodShortcutEnabled = value
                    }
                Toggle("“។” Shortcut", isOn: $khanShortcut)
                    .onChange(of: khanShortcut) { value in
                        SharedStore.khanShortcutEnabled = value
                    }
                Toggle("Smart Punctuation", isOn: $smartPunctuation)
                    .onChange(of: smartPunctuation) { value in
                        SharedStore.smartPunctuationEnabled = value
                    }
            } footer: {
                Text("Auto-Correction fixes obvious typos in English and Khmer when you press space or punctuation, but leaves unknown Khmer words like names alone. Backspace right after a correction to undo it for good. “.” Shortcut: double tap space on the Latin keyboard for “. ”. “។” Shortcut: the same on the Khmer keyboard for “។ ”. Smart Punctuation types curly quotes and turns -- into —.")
            }

            Section {
                Picker("Context model", selection: $realWordModel) {
                    Text("Word statistics").tag(RealWordModel.ngram)
                    Text("Neural model").tag(RealWordModel.neural)
                }
                .onChange(of: realWordModel) { value in
                    SharedStore.realWordModel = value
                }
            } header: {
                Text("Real-word correction")
            } footer: {
                Text("Fixes a typo that makes another English word, like “I came form the office” → “from”. Word statistics fixes it when you press space. The neural model, the default, reads the whole sentence and fixes it after the next word, with fewer false fixes.")
            }

            Section {
                Toggle("Roman → Khmer suggestions", isOn: $romanEnabled)
                    .onChange(of: romanEnabled) { value in
                        SharedStore.romanCorrectionEnabled = value
                    }
                if romanEnabled {
                    TipRow("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                    TipRow("Tap + to type the Khmer for a roman word the bar doesn't know. It remembers it.", "plus", .teach)
                }
                Toggle("Repeat sign ៗ", isOn: $repeatEnabled)
                    .onChange(of: repeatEnabled) { value in
                        SharedStore.khmerRepeatEnabled = value
                    }
            } header: {
                Text("Khmer")
            } footer: {
                Text("“Roman → Khmer suggestions” suggests Khmer for words typed in Latin letters; with Auto-Correction on, space converts a word with one clear Khmer spelling. “Repeat sign ៗ” turns ក្រុម typed twice into ក្រុមៗ, or only suggests it with Auto-Correction off. Changes apply the next time the keyboard opens.")
            }

            Section {
                Toggle("Swipe typing", isOn: $swipeEnabled)
                    .onChange(of: swipeEnabled) { value in
                        SharedStore.swipeEnabled = value
                    }
                if swipeEnabled {
                    Toggle("Colorful trail", isOn: $colourfulTrail)
                        .onChange(of: colourfulTrail) { value in
                            SharedStore.colourfulSwipeTrail = value
                        }
                    Toggle("Autospace", isOn: $swipeAutospace)
                        .onChange(of: swipeAutospace) { value in
                            SharedStore.swipeAutospace = value
                        }
                    TipRow("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", "scribble.variable", .swipe)
                }
            } footer: {
                Text("Works on both the Khmer and Latin layouts: drag across the keys to type a whole word, and tap a suggestion to correct it. Autospace adds a space after each swiped English word.")
            }
            Section {
                Picker("Backspace swipe deletes", selection: $dragDeleteByWord) {
                    Text("Characters").tag(false)
                    Text("Words").tag(true)
                }
                .onChange(of: dragDeleteByWord) { value in
                    SharedStore.dragDeleteByWord = value
                }
            } footer: {
                Text("Drag left from the backspace key to delete; drag back to restore.")
            }
            Section {
                Toggle("Vibration", isOn: $keyVibration)
                    .onChange(of: keyVibration) { value in SharedStore.keyVibrationEnabled = value }
            } header: {
                Text("Key presses")
            } footer: {
                Text("Vibration needs Full Access. Key sounds follow Settings › Sounds & Haptics › Keyboard Feedback.")
            }
        }
        .navigationTitle("Typing")
    }
}

struct ClipboardSettingsView: View {
    @State private var enabled = SharedStore.clipboardHistoryEnabled
    @State private var items = ClipboardHistory.pruned(SharedStore.clipboardItems)
    @State private var newSnippet = ""

    private var snippets: [ClipboardItem] { items.filter(\.pinned) }

    var body: some View {
        List {
            Section {
                Toggle("Clipboard history", isOn: $enabled)
                    .onChange(of: enabled) { value in
                        SharedStore.clipboardHistoryEnabled = value
                    }
            } footer: {
                Text("Adds a clipboard button to quick settings (tap the Akkhara logo) listing your snippets and up to 20 items copied in the last day. Skips one-time codes and passwords. Needs Full Access; everything stays on this device.")
            }

            Section {
                stepRow(1, "Open the list once, and tap “Allow Paste” when iOS asks.")
                stepRow(2, "Open Settings › Akkhara Keyboard › Paste from Other Apps.")
                stepRow(3, "Choose “Allow”.")
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("Open Settings", systemImage: "arrow.up.forward.app")
                }
            } header: {
                Text("Stop “Allow Paste” questions")
            } footer: {
                Text("Without this, iOS asks each time the keyboard reads something copied in another app. The option appears in Settings once iOS has asked.")
            }

            Section {
                ForEach(snippets, id: \.text) { item in
                    Text(verbatim: item.text).lineLimit(3)
                }
                .onDelete { offsets in
                    let removed = Set(offsets.map { snippets[$0].text })
                    save(items.filter { !removed.contains($0.text) })
                }
                HStack {
                    TextField("New snippet", text: $newSnippet, axis: .vertical)
                    Button("Add") {
                        let text = newSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        save([ClipboardItem(text: text, date: Date(), pinned: true)]
                             + items.filter { $0.text != text })
                        newSnippet = ""
                    }
                    .disabled(newSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } header: {
                Text("Snippets")
            } footer: {
                Text("Snippets stay at the top of the list until you delete them. Pin a copied item in the keyboard to keep it here too.")
            }

            Section {
                Button("Clear history", role: .destructive) {
                    save(snippets)
                }
            } footer: {
                Text("Removes everything but your snippets.")
            }
        }
        .onAppear { items = ClipboardHistory.pruned(SharedStore.clipboardItems) }
        .navigationTitle("Clipboard")
    }

    private func save(_ newItems: [ClipboardItem]) {
        items = newItems
        SharedStore.clipboardItems = newItems
    }
}

struct LearningSettingsView: View {
    @State private var wordLearning = SharedStore.wordLearningEnabled
    @State private var confirmForget = false
    @State private var backupURL: URL?
    @State private var isRestoring = false
    @State private var pendingRestore: Data?
    @State private var backupError: String?

    var body: some View {
        List {
            Section {
                Toggle("Learn from my typing", isOn: $wordLearning)
                    .onChange(of: wordLearning) { value in
                        SharedStore.wordLearningEnabled = value
                    }
                Button("Forget learned words", role: .destructive) { confirmForget = true }
                    .confirmationDialog("Forget learned words?", isPresented: $confirmForget,
                                        titleVisibility: .visible) {
                        Button("Forget", role: .destructive) { SharedStore.learnedWordsResetCount += 1 }
                    } message: {
                        Text("The keyboard clears them the next time it opens.")
                    }
            } footer: {
                Text("Ranks the words you use, in Khmer, English and French, higher in suggestions, and remembers the corrections you undo or pick, and the Khmer words you pick for roman spellings. Everything stays on this device.")
            }

            Section {
                NavigationLink {
                    LearnedWordsView()
                } label: {
                    Label("Learned words", systemImage: "text.book.closed")
                }
                NavigationLink {
                    CustomMappingsView()
                } label: {
                    Label("Custom dictionary", systemImage: "character.book.closed")
                }
            }

            Section {
                Button {
                    do { backupURL = try DataBackup.export() } catch { backupError = error.localizedDescription }
                } label: {
                    Label("Back up all data", systemImage: "square.and.arrow.up")
                }
                Button {
                    isRestoring = true
                } label: {
                    Label("Restore from backup", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Saves your settings, layouts, custom dictionary, pinned clipboard snippets and everything the keyboard learned to one file, to keep or to move to another install. The keyboard’s part is as of the last time it closed, and needs Full Access. Restoring replaces what’s here.")
            }
        }
        .navigationTitle("Learning & Dictionary")
        .sheet(isPresented: Binding(get: { backupURL != nil }, set: { if !$0 { backupURL = nil } }),
               onDismiss: DataBackup.removeExport) {
            if let backupURL {
                ActivityView(url: backupURL) { self.backupURL = nil }
            }
        }
        .fileImporter(isPresented: $isRestoring, allowedContentTypes: [.propertyList]) { result in
            do {
                let url = try result.get()
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                pendingRestore = try Data(contentsOf: url)
            } catch {
                backupError = error.localizedDescription
            }
        }
        .confirmationDialog("Replace all data with this backup?",
                            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                guard let data = pendingRestore else { return }
                do {
                    try DataBackup.restore(data)
                    wordLearning = SharedStore.wordLearningEnabled
                } catch {
                    backupError = error.localizedDescription
                }
            }
        } message: {
            Text("The keyboard loads it the next time it opens.")
        }
        .alert("Couldn’t back up or restore", isPresented: Binding(get: { backupError != nil },
                                                                  set: { if !$0 { backupError = nil } })) {
        } message: {
            Text(backupError ?? "")
        }
    }
}

/// A tip with its demo, collapsed by default: a long list of looping demos is hard to scan.
/// Shown on the Tips page and under the option it belongs to.
struct TipRow: View {
    let text: LocalizedStringKey
    let icon: String
    let demo: TipDemo.Kind

    init(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) {
        self.text = text
        self.icon = icon
        self.demo = demo
    }

    var body: some View {
        DisclosureGroup {
            TipDemo(kind: demo)
        } label: {
            Label(text, systemImage: icon)
        }
    }
}

struct TipsView: View {
    private func tip(_ text: LocalizedStringKey, _ icon: String, _ demo: TipDemo.Kind) -> some View {
        TipRow(text, icon, demo)
    }

    var body: some View {
        List {
            Section("Both keyboards") {
                tip("Tap ⇄ to switch between Khmer and English.", "arrow.left.arrow.right", .switchLanguage)
                tip("Touch and hold a key to type its secondary symbol. A dot on a key means it holds more, such as ៀ on ផ.", "hand.tap", .longPress)
                tip("Hold or slide the space bar to move the cursor.", "character.cursor.ibeam", .spaceSlide)
                tip("Swipe across the letters to type a whole word, then tap a suggestion to correct it.", "scribble.variable", .swipe)
            }

            Section("Khmer keyboard") {
                tip("Flick a consonant up to type its subscript, such as ្រ.", "arrow.up", .flick)
                tip("Flick a consonant down to type its shifted character, such as គ on ក.", "arrow.down", .flickDown)
                tip("Hold ់ to get the mark that suits the letter before it, such as ៏ after ក.", "hand.point.up.left", .diacritic)
                tip("Type a vowel twice to add its final sign: ា ា gives ាំ, and ុ ុ gives ុះ.", "repeat", .doubleVowel)
                tip("Type ញ then ំ to get ខ្ញុំ in one go.", "text.insert", .khnhom)
                tip("Type ។ twice to get ៕, the end-of-text mark.", "arrow.2.squarepath", .doubleStop)
            }

            Section("Khmerism layout") {
                tip("ំ and ់ sit beside the space bar. Flick ំ down to type ។.", "space", .khmerismStop)
                tip("Flick a top-row letter down to type its digit, such as ១ on ហ.", "number", .khmerismDigit)
                tip("Hold ៉ to get the mark that suits the letter before it, such as ៏ after ក.", "hand.point.up.left", .khmerismDiacritic)
            }

            Section("Latin keyboard") {
                tip("Type a Khmer word in Latin letters to get it in Khmer script.", "character.bubble", .roman)
                tip("Tap + to type the Khmer for a roman word the bar doesn't know. It remembers it.", "plus", .teach)
            }

            Section("Suggestion bar") {
                tip("Tap the Akkhara logo for quick settings.", "switch.2", .logo)
                tip("After you copy text, tap Paste. This needs Full Access.", "doc.on.clipboard", .paste)
                tip("Swipe down on the logo to hide the keyboard.", "keyboard.chevron.compact.down", .hideKeyboard)
                tip("Tap Search in the emoji panel to find an emoji.", "magnifyingglass", .emojiSearch)
            }
        }
        .navigationTitle("Tips")
    }
}

/// A looping animation on the real key layouts, driven purely by the clock so it needs no state.
struct TipDemo: View {
    enum Kind { case switchLanguage, longPress, spaceSlide, swipe, flick, flickDown, roman, teach, logo, paste, hideKeyboard, emojiSearch,
         doubleVowel, khnhom, doubleStop, diacritic, khmerismStop, khmerismDigit, khmerismDiacritic }

    let kind: Kind
    /// The Khmer layout drawn: Khmerism for its own tips, otherwise the
    /// user's layout when it has the keys the demo presses where its tip
    /// says, NiDA (the layout the tips are written for) when it doesn't.
    private let layout: KhmerLayout

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .khmerismStop, .khmerismDigit, .khmerismDiacritic: layout = .khmerism
        default:
            let mine = SharedStore.selectedLayout
            layout = Self.fits(kind, mine) ? mine : .nida
        }
    }

    private static func fits(_ kind: Kind, _ layout: KhmerLayout) -> Bool {
        let keys = KeyboardLayouts.khmerAlphabet(layout, shifted: kind == .khnhom).joined()
        func key(_ c: String) -> Key? { keys.first { $0.action == .character(c) } }
        func has(_ cs: String...) -> Bool { cs.allSatisfy { key($0) != nil } }
        switch kind {
        case .longPress: return key("ផ")?.alternates.contains("ៀ") == true
        case .swipe: return has("ខ", "ម", "េ", "រ")
        case .flick: return has("រ")
        case .flickDown: return key("ក")?.subLabel == "គ"
        case .doubleVowel: return has("ក", "ា")
        case .khnhom: return has("ញ", "ំ")
        case .doubleStop: return has("។")
        case .diacritic: return has("ក") && key("់")?.alternates.contains("៏") == true
        default: return true
        }
    }

    /// The key a flick-down demo flicks and what it types.
    private var flickDown: (key: String, typed: String) {
        switch kind {
        case .khmerismStop: return ("ំ", "។")
        case .khmerismDigit: return ("ហ", "១")
        default: return ("ក", "គ")
        }
    }

    /// The diacritic key a diacritic demo holds.
    private var markKey: String { kind == .khmerismDiacritic ? "៉" : "់" }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let period = 3.0

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            let p = reduceMotion ? 0.75 : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            VStack(spacing: 8) {
                top(p).font(.title3).frame(height: 36)
                GridPreview(grid: grid(p), rowHeight: 34, pressed: pressed(p), finger: finger(p),
                            swipe: kind == .swipe ? (["ខ", "ម", "េ", "រ"], seg(p, 0.1, 0.6)) : nil)
                    .opacity(kind == .hideKeyboard ? (p < 0.85 ? 1 - seg(p, 0.55, 0.75) : seg(p, 0.85, 1)) : 1)
            }
            .padding(8)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityHidden(true)
    }

    /// 0...1 progress of `p` through the window a...b.
    private func seg(_ p: Double, _ a: Double, _ b: Double) -> Double { min(max((p - a) / (b - a), 0), 1) }
    private func within(_ p: Double, _ a: Double, _ b: Double) -> Bool { p >= a && p < b }

    private func grid(_ p: Double) -> KeyboardGrid {
        switch kind {
        case .switchLanguage: return KeyboardLayouts.grid(language: p < 0.45 ? .khmer : .english, page: .normal)
        case .longPress, .swipe, .flick, .flickDown, .doubleVowel, .doubleStop, .diacritic,
             .khmerismStop, .khmerismDigit, .khmerismDiacritic:
            return KeyboardLayouts.khmerAlphabet(layout, shifted: false)
        // ញ and ំ are shift characters on NiDA.
        case .khnhom: return KeyboardLayouts.khmerAlphabet(layout, shifted: true)
        case .teach: return KeyboardLayouts.grid(language: p < 0.4 ? .english : .khmer, page: .normal)
        default: return KeyboardLayouts.grid(language: .english, page: .normal)
        }
    }

    /// The key under the finger at this moment.
    private func pressed(_ p: Double) -> (Key) -> Bool {
        switch kind {
        case .switchLanguage: return { within(p, 0.3, 0.45) && $0.action == .modeChange }
        case .longPress: return { within(p, 0.1, 0.8) && $0.action == .character("ផ") }
        case .spaceSlide: return { within(p, 0.1, 0.9) && $0.action == .space }
        case .swipe: return { _ in false }
        case .flick: return { within(p, 0.2, 0.7) && $0.action == .character("រ") }
        case .flickDown, .khmerismStop, .khmerismDigit:
            let key = flickDown.key
            return { within(p, 0.2, 0.7) && $0.action == .character(key) }
        case .teach: return { _ in false }
        case .roman:
            let t = 5 * seg(p, 0.05, 0.45)
            let letter = String(Array("sneha")[min(Int(t), 4)])
            return { (within(p, 0.05, 0.45) && t - t.rounded(.down) < 0.7 && $0.action == .character(letter))
                || (within(p, 0.5, 0.6) && $0.action == .space) }
        case .logo, .paste, .hideKeyboard: return { _ in false }
        case .emojiSearch:
            let t = 3 * seg(p, 0.1, 0.5)
            let letter = String(Array("cat")[min(Int(t), 2)])
            return { within(p, 0.1, 0.5) && t - t.rounded(.down) < 0.7 && $0.action == .character(letter) }
        case .doubleVowel:
            return { (within(p, 0.05, 0.15) && $0.action == .character("ក"))
                || ((within(p, 0.3, 0.4) || within(p, 0.5, 0.6)) && $0.action == .character("ា")) }
        case .khnhom:
            return { (within(p, 0.15, 0.3) && $0.action == .character("ញ"))
                || (within(p, 0.45, 0.6) && $0.action == .character("ំ")) }
        case .doubleStop:
            return { (within(p, 0.15, 0.25) || within(p, 0.35, 0.45)) && $0.action == .character("។") }
        case .diacritic, .khmerismDiacritic:
            let mark = markKey
            return { (within(p, 0.05, 0.15) && $0.action == .character("ក"))
                || (within(p, 0.3, 0.8) && $0.action == .character(mark)) }
        }
    }

    private func finger(_ p: Double) -> CGSize {
        switch kind {
        case .spaceSlide: return CGSize(width: -50 * seg(p, 0.25, 0.8), height: 0)
        case .flick: return CGSize(width: 0, height: -26 * seg(p, 0.3, 0.55))
        case .flickDown, .khmerismStop, .khmerismDigit: return CGSize(width: 0, height: 26 * seg(p, 0.3, 0.55))
        default: return .zero
        }
    }

    /// The text field, popup or suggestion bar above the keyboard.
    @ViewBuilder private func top(_ p: Double) -> some View {
        switch kind {
        case .switchLanguage: Text(verbatim: p < 0.45 ? "ខ្មែរ" : "English")
        case .longPress:
            if within(p, 0.4, 0.8) {
                // The key's alternates, then its shift character nearest the key, as the real popup lays them out.
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        ForEach(["ឰ", "ឳ", "ឧ", "ឪ", "ឩ", "ឿ", "ៀ", "ភ"], id: \.self) { c in
                            Text(verbatim: c).font(.system(size: 20)).frame(width: 34, height: 34)
                                .background(c == "ភ" && p > 0.6 ? Color.secondary.opacity(0.6) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .background(Color.secondary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                Text(verbatim: p >= 0.8 ? "ភ" : "")
            }
        case .spaceSlide:
            let n = Int((11 - 6 * seg(p, 0.25, 0.8)).rounded())
            let text = "Hello world"
            Text(verbatim: "\(text.prefix(n))|\(text.dropFirst(n))")
        case .swipe: Text(verbatim: p < 0.65 ? "" : "ខ្មែរ")
        case .flick: Text(verbatim: p > 0.65 ? "ក្រ" : "ក")
        case .flickDown: Text(verbatim: p > 0.65 ? "គ" : "ក")
        case .khmerismStop: Text(verbatim: p > 0.65 ? "ទៅ។" : "ទៅ")
        case .khmerismDigit: Text(verbatim: p > 0.65 ? "១" : "")
        case .doubleVowel: Text(verbatim: p < 0.05 ? "" : p < 0.3 ? "ក" : p < 0.5 ? "កា" : "កាំ")
        case .khnhom: Text(verbatim: p < 0.15 ? "" : p < 0.45 ? "ញ" : "ខ្ញុំ")
        case .doubleStop: Text(verbatim: p < 0.15 ? "" : p < 0.35 ? "។" : "៕")
        case .diacritic, .khmerismDiacritic:
            if within(p, 0.4, 0.8) {
                // The key's popup as the real keyboard builds it after ក: the adapted mark first.
                let key = KeyboardLayouts.khmerAlphabet(layout, shifted: false).joined().first { $0.action == .character(markKey) }
                let items = key.map { KeyAlternates.items(for: TypingRules.adaptingDiacritic($0, to: "៏")) } ?? []
                HStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(items, id: \.self) { c in
                            Text(verbatim: c).font(.system(size: 20)).frame(width: 34, height: 34)
                                .background(c == "៏" ? Color.secondary.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .background(Color.secondary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                    Spacer(minLength: 0)
                }
            } else {
                Text(verbatim: p < 0.05 ? "" : p < 0.8 ? "ក" : "ក៏")
            }
        case .teach:
            if p < 0.4 {
                HStack(spacing: 4) {
                    logo(down: false)
                    ForEach(["kdam", "kdams"], id: \.self) { Text(verbatim: $0).font(.system(size: 18)).frame(maxWidth: .infinity) }
                    Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 34).scaleEffect(within(p, 0.25, 0.35) ? 0.85 : 1)
                        .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(within(p, 0.25, 0.35) ? 1 : 0) }
                }
            } else {
                Text(verbatim: p < 0.7 ? "kdam → ក្ដា" : "kdam → ក្ដាម")
            }
        case .roman:
            Text(verbatim: p < 0.6 ? String("sneha".prefix(Int((5 * seg(p, 0.05, 0.45)).rounded(.up)))) : "ស្នេហា")
        case .logo:
            HStack(spacing: 4) {
                logo(down: within(p, 0.2, 0.3))
                if p > 0.35 {
                    HStack(spacing: 0) {
                        toggle("a→ក"); divider; toggle("EN"); divider; toggle("FR"); divider
                        Image(systemName: "textformat.abc.dottedunderline").font(.system(size: 13)).padding(.horizontal, 16)
                        Spacer(minLength: 0)
                        divider
                        Image(systemName: "gearshape").padding(.horizontal, 12)
                    }
                } else {
                    candidates
                }
            }
        case .hideKeyboard:
            // The logo follows the finger down, as the real one does.
            let drop = 30 * seg(p, 0.2, 0.55)
            HStack(spacing: 4) {
                logo(down: within(p, 0.2, 0.6), drop: drop)
                candidates
            }
        case .emojiSearch:
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text(verbatim: String("cat".prefix(Int((3 * seg(p, 0.1, 0.5)).rounded(.up)))))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 16)).padding(.horizontal, 10).frame(width: 120, height: 32)
                .background(Color(.tertiarySystemFill), in: Capsule())
                Text(verbatim: p > 0.5 ? "🐈 🐱 😺" : "")
                Spacer(minLength: 0)
            }
        case .paste:
            HStack(spacing: 4) {
                logo(down: false)
                if p < 0.45 {
                    pasteChip(down: within(p, 0.3, 0.4)).frame(maxWidth: .infinity)
                } else {
                    candidates
                }
            }
        }
    }

    private func logo(down: Bool, drop: CGFloat = 0) -> some View {
        Image("TipLogo").resizable().scaledToFit().frame(width: 28, height: 28)
            .frame(width: 34, height: 34).scaleEffect(down ? 0.85 : 1)
            .opacity(max(0.3, 1 - drop / 60))
            .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(down ? 1 : 0) }
            .offset(y: drop)
    }

    /// The suggestion bar's usual candidates, three to a row.
    private var candidates: some View {
        HStack(spacing: 0) {
            ForEach(["the", "to", "that"], id: \.self) { Text(verbatim: $0).font(.system(size: 18)).frame(maxWidth: .infinity) }
        }
    }

    private func toggle(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 18, weight: .regular).width(.compressed)).padding(.horizontal, 16)
    }

    private var divider: some View { Color.secondary.opacity(0.4).frame(width: 1, height: 16) }

    /// The paste chip: a gradient tile, the kind of content, and the hint.
    private func pasteChip(down: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Text").font(.system(size: 15, weight: .semibold))
                Text(verbatim: "Paste from clipboard").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3).padding(.leading, 3).padding(.trailing, 16)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 11))
        .scaleEffect(down ? 0.95 : 1)
        .overlay { Circle().fill(Color.primary.opacity(0.3)).frame(width: 26, height: 26).opacity(down ? 1 : 0) }
    }
}

/// The extension's recent touch log, newest first.
struct TouchLogView: View {
    @State private var lines = SharedStore.gestureLog.reversed() as [String]

    var body: some View {
        List {
            if lines.isEmpty {
                Text("Nothing logged yet. Turn on Swipe typing and type for a while.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption.monospaced())
            }
        }
        .navigationTitle(Text(verbatim: "Touch log"))
        .refreshable { lines = SharedStore.gestureLog.reversed() }
        .toolbar {
            Button("Clear") { SharedStore.gestureLog = []; lines = [] }
        }
    }
}
