import SwiftUI

private extension ReadingMode {
    var symbol: String {
        switch self {
        case .slide: "rectangle.portrait.on.rectangle.portrait"
        case .instant: "book.pages"
        case .scroll: "scroll"
        }
    }
}

extension View {
    func readingSheet() -> some View {
        presentationDetents([.height(446), .large])
            .presentationDragIndicator(.hidden)
            .presentationBackground(.regularMaterial)
            .presentationCornerRadius(44)
    }
}

struct Typography: View {
    @Environment(Library.self) private var library
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.dismiss) private var dismiss
    @State private var customize = false
    @State private var deviceBrightness = 0.5

    private var style: Typesetting { library.style.resolved(systemDark: systemScheme == .dark) }
    private var fill: Color { Color.primary.opacity(0.08) }
    private var choices: [Paper] {
        [.white, .grey, .cream, style.page == .black ? .black : .bold, .sand, style.page == .green ? .green : .focus]
    }

    var body: some View {
        @Bindable var library = library
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 21, weight: .medium))
                            .frame(width: 44, height: 44).readingCircle()
                    }.accessibilityLabel("Закрыть")
                    Text("Темы и настройки").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                }
                .padding(.horizontal, -13).padding(.bottom, 13)

                HStack(spacing: 10) {
                    HStack(spacing: 0) {
                        sizeButton(larger: false)
                        Divider().frame(height: 34)
                        sizeButton(larger: true)
                    }.background(fill, in: Capsule())
                    HStack(spacing: 0) {
                        Menu {
                            Picker("Режим чтения", selection: $library.readingMode) {
                                ForEach(ReadingMode.allCases, id: \.self) { mode in
                                    Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                                }
                            }
                        } label: {
                            tileIcon(library.readingMode.symbol)
                        }
                        .menuOrder(.fixed)
                        .accessibilityLabel("Режим чтения")
                        .accessibilityValue(library.readingMode.rawValue)
                        .accessibilityIdentifier("readingMode")
                        Menu {
                            Picker(
                                "Оформление",
                                selection: Binding(
                                    get: { library.style.appearance ?? .theme },
                                    set: { library.style.appearance = $0 })
                            ) {
                                ForEach(ReadingAppearance.allCases, id: \.self) { mode in
                                    Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                                }
                            }
                            Section("Другие темы") {
                                ForEach([Paper.green, .black], id: \.self) { paper in
                                    Button(paper.label) { library.selectTheme(paper) }
                                }
                            }
                        } label: {
                            tileIcon((library.style.appearance ?? .theme).symbol)
                        }.accessibilityLabel("Оформление и другие темы").accessibilityIdentifier("appearanceMode")
                    }
                    .frame(maxWidth: 126)
                    .background(fill, in: Capsule())
                }
                HStack(spacing: 7) {
                    Button {
                        library.brightness = nil
                    } label: {
                        Image(systemName: "sun.min.fill").font(.system(size: 17)).frame(width: 20, height: 40)
                    }.accessibilityLabel("Вернуть системную яркость")
                    Slider(
                        value: Binding(
                            get: { library.brightness ?? deviceBrightness },
                            set: { library.brightness = $0 }), in: 0...1
                    )
                    .accessibilityLabel("Яркость экрана")
                    Image(systemName: "sun.max.fill").font(.system(size: 17))
                }.padding(.top, 8).padding(.bottom, 20)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 16) {
                    ForEach(choices, id: \.self) { paper in sample(paper) }
                }
                Button {
                    customize = true
                } label: {
                    Label("Настроить", systemImage: "gearshape")
                        .font(.headline)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(fill, in: Capsule())
                }
                .padding(.top, 16).accessibilityIdentifier("customizeTheme")
            }
            .padding(.horizontal, 28).padding(.top, 15).padding(.bottom, 18)
            .frame(maxWidth: 490).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .preferredColorScheme(library.style.preferredScheme)
        .foregroundStyle(Color.primary).tint(.primary)
        .onAppear {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            deviceBrightness = Double(
                scenes.first { $0.activationState == .foregroundActive }?.screen.brightness ?? 0.5)
        }
        .sheet(isPresented: $customize) {
            CustomizeTheme(
                style: style,
                defaults: library.theme(style.page, defaults: true).resolved(systemDark: systemScheme == .dark)
            ) { draft in
                var next = draft
                next.appearance = library.style.appearance
                library.style = next
            }
        }
    }

    private func sample(_ paper: Paper) -> some View {
        let saved = library.theme(paper)
        let theme = saved.resolved(systemDark: systemScheme == .dark)
        let customized = saved != library.theme(paper, defaults: true)
        let selected = style.page == paper
        let color = Color(uiColor: theme.foreground)
        let face = theme.font == .original && paper == .white ? Typeface.sans : theme.font
        let font = face.resolve(Face(), size: 29, heavy: theme.heavy)
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return Button {
            library.selectTheme(paper)
        } label: {
            VStack(spacing: 1) {
                Text("Аа").font(Font(font))
                Text(paper.label).font(Font(font.withSize(15))).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity).frame(height: 81)
            .background(theme.background, in: shape)
            .overlay(
                shape.strokeBorder(
                    selected ? Color.primary : Color.primary.opacity(0.045), lineWidth: selected ? 3 : 0.65)
            )
            .overlay(alignment: .topTrailing) {
                if customized {
                    Image(systemName: "asterisk").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(color.opacity(0.65)).padding(10)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(paper.label)
        .accessibilityValue(customized ? "Настроено" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tileIcon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 21)).frame(maxWidth: .infinity).frame(height: 46)
            .contentShape(Rectangle())
    }

    private func sizeButton(larger: Bool) -> some View {
        Button {
            library.style.size = max(13, min(36, style.size + (larger ? 1 : -1)))
        } label: {
            Text("A").font(.system(size: larger ? 22 : 15, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity).frame(height: 46).contentShape(Rectangle())
        }
        .accessibilityLabel(larger ? "Крупнее" : "Мельче")
        .accessibilityValue("\(Int(style.size))")
        .disabled(larger ? style.size >= 36 : style.size <= 13)
    }
}

private extension ReadingAppearance {
    var symbol: String {
        switch self {
        case .theme: "sun.horizon.fill"
        case .light: "sun.max"
        case .dark: "moon"
        case .system: "iphone"
        }
    }
}

private struct TypefaceMenu: View {
    @Binding var font: Typeface
    let heavy: Bool

    var body: some View {
        Menu {
            Picker("Шрифт", selection: $font) {
                ForEach(Typeface.allCases, id: \.self) { face in
                    Text(face.rawValue).font(Font(face.resolve(Face(), size: 17, heavy: false))).tag(face)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(font.rawValue).font(Font(font.resolve(Face(), size: 16, heavy: heavy)))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .medium))
            }.padding(.horizontal, 8).frame(minHeight: 40).contentShape(Rectangle())
        }
        .accessibilityLabel("Шрифт")
        .accessibilityValue(font.rawValue)
    }
}

private struct CustomizeTheme: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Typesetting
    private let defaults: Typesetting
    let save: (Typesetting) -> Void
    private let sample =
        "Когда поднялся туман, на берегу зажёгся маяк.\nВетер стих. С моря доносился глухой плеск волн, и вдалеке медленно проплывал парусник с белыми огнями."

    init(style: Typesetting, defaults: Typesetting, save: @escaping (Typesetting) -> Void) {
        _draft = State(initialValue: style)
        self.defaults = defaults
        self.save = save
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextSample(style: draft, text: sample)
                    .padding(.horizontal, draft.margin)
                    .padding(.top, 14)
                    .frame(height: 156)
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.76), .init(color: .clear, location: 1)],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .background(draft.background)
                    .accessibilityIdentifier("liveSample")
                Form {
                    Section {
                        HStack {
                            Label("Шрифт", systemImage: "textformat")
                            Spacer()
                            TypefaceMenu(font: $draft.font, heavy: draft.heavy)
                        }
                        Toggle(isOn: $draft.heavy) { Label("Жирный шрифт", systemImage: "bold") }
                    }
                    Section("Интервалы и поля") {
                        adjustment("Между строками", "line.3.horizontal", $draft.spacing, 1...1.9, 0.05)
                        adjustment("Между буквами", "textformat.abc", $draft.tracking, -0.5...2, 0.1)
                        adjustment(
                            "Между словами", "arrow.left.and.right",
                            Binding(get: { draft.wordSpacing ?? 0 }, set: { draft.wordSpacing = $0 }), -1...8, 0.5)
                        adjustment("Между абзацами", "paragraphsign", $draft.paragraph, 0...32, 1)
                        adjustment(
                            "Поля страницы", "arrow.left.and.right.righttriangle.left.righttriangle.right",
                            $draft.margin, 12...54, 2)
                    }
                    Section {
                        Toggle("Выравнивание по ширине", isOn: $draft.justified)
                        Toggle("Переносы слов", isOn: $draft.hyphens)
                    }
                    Section {
                        Button("Сбросить тему") { draft = defaults }
                    }
                }
            }
            .navigationTitle("Настройка темы").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(draft.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        save(draft); dismiss()
                    }.bold()
                }
            }
        }
        .tint(.vermilion).preferredColorScheme(draft.dark ? .dark : .light)
    }

    private func adjustment(
        _ name: String, _ symbol: String, _ value: Binding<Double>,
        _ bounds: ClosedRange<Double>, _ step: Double
    ) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(name).font(.subheadline)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2))))
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(.secondary)
                Slider(value: value, in: bounds, step: step).accessibilityLabel(name)
            }
        }.padding(.vertical, 4)
    }
}

/// Render with the same attributed text pipeline as the book, including paragraph and word spacing.
struct TextSample: UIViewRepresentable, Equatable {
    let style: Typesetting
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = false
        view.isUserInteractionEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let paragraph = Chapter(title: "", text: text)
        view.attributedText = Typesetter(style: style, size: view.bounds.size, directory: URL.temporaryDirectory)
            .compose(paragraph, marks: [])
        view.setContentOffset(.zero, animated: false)
    }

    // Inside a vertical scroll view, expose the full height of the typeset quote.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard proposal.height == nil, let width = proposal.width, width > 0 else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }
}
