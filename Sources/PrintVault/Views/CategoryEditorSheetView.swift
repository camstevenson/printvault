import SwiftUI

struct CategoryEditorSheetView: View {
    let isEditing: Bool
    @Binding var name: String
    @Binding var iconName: String
    /// Explicit hex color chosen for the category, or `nil` to match the default macOS sidebar icon color.
    @Binding var customColorHex: String?
    let onCancel: () -> Void
    let onSave: () -> Void

    @State private var iconSearchText: String = ""
    @State private var pickerColor: Color = .accentColor
    @State private var isSyncingPickerColor: Bool = false
    @FocusState private var isNameFieldFocused: Bool

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var resolvedColor: Color {
        if let hex = customColorHex, let color = Color(hex: hex) {
            return color
        }
        return .accentColor
    }

    private var normalizedSelectedHex: String? {
        guard let hex = customColorHex, Color(hex: hex) != nil else { return nil }
        return hex.uppercased()
    }

    private var selectedColorLabel: String {
        guard let hex = normalizedSelectedHex else { return "Default" }
        if let preset = SidebarIconSupport.categoryColorPresets.first(where: { $0.hex.uppercased() == hex }) {
            return preset.name
        }
        return hex
    }

    private var filteredGroups: [CategoryIconGroup] {
        SidebarIconSupport.filteredIconGroups(matching: iconSearchText)
    }

    private var customSymbolMatch: String? {
        SidebarIconSupport.customSymbolCandidate(for: iconSearchText)
    }

    private var hasCustomSelectedIcon: Bool {
        let normalized = SidebarIconSupport.normalizedCategorySymbol(iconName)
        return !SidebarIconSupport.categoryIconChoices.contains(normalized)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header & Live Sidebar Preview
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(resolvedColor.opacity(0.16))
                        .frame(width: 42, height: 42)
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(resolvedColor.opacity(0.35), lineWidth: 1)
                        .frame(width: 42, height: 42)
                    Image(systemName: iconName)
                        .font(.title3)
                        .symbolVariant(.none)
                        .foregroundStyle(resolvedColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(isEditing ? "Edit Category" : "Create Category")
                        .font(.headline)
                    Text(trimmedName.isEmpty ? "New Category" : trimmedName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }

            // Category Name
            TextField("Category Name (e.g. Multiboard, Voron Parts, Desk Setup)", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isNameFieldFocused)

            // Color Swatches (Default + Presets + Custom ColorPicker)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Color")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(selectedColorLabel)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 4) {
                    // Default (matches non-category sidebar icons)
                    let isDefaultSelected = normalizedSelectedHex == nil
                    Button {
                        customColorHex = nil
                        syncPickerColor(to: .accentColor)
                    } label: {
                        ZStack {
                            Image(systemName: "circle.inset.filled")
                                .font(.system(size: 16))
                                .foregroundStyle(Color.accentColor)
                            if isDefaultSelected {
                                Circle()
                                    .strokeBorder(Color.primary.opacity(0.7), lineWidth: 1.75)
                                    .frame(width: 22, height: 22)
                            }
                        }
                        .frame(width: 23, height: 23)
                    }
                    .buttonStyle(.plain)
                    .help("Default (Matches Sidebar Icons)")
                    .accessibilityLabel("Default Sidebar Color")

                    ForEach(SidebarIconSupport.categoryColorPresets) { preset in
                        let isSelected = normalizedSelectedHex == preset.hex.uppercased()
                        Button {
                            customColorHex = preset.hex
                            syncPickerColor(to: preset.color)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 16, height: 16)
                                if isSelected {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.7), lineWidth: 1.75)
                                        .frame(width: 22, height: 22)
                                }
                            }
                            .frame(width: 23, height: 23)
                        }
                        .buttonStyle(.plain)
                        .help(preset.name)
                        .accessibilityLabel(preset.name)
                    }

                    Spacer(minLength: 6)

                    ColorPicker("Custom Color", selection: $pickerColor, supportsOpacity: false)
                        .labelsHidden()
                        .fixedSize()
                        .help("Choose Custom Color…")
                }
            }

            // Searchable Categorized SF Symbol Picker
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Icon")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(iconName)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    TextField("Search icons or type any SF Symbol name…", text: $iconSearchText)
                        .textFieldStyle(.plain)
                    if !iconSearchText.isEmpty {
                        Button("Clear Icon Search", systemImage: "xmark.circle.fill") {
                            iconSearchText = ""
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let customSymbol = customSymbolMatch {
                            iconGroupSection(
                                title: "Matching SF Symbol",
                                options: [CategoryIconOption(symbolName: customSymbol, label: customSymbol)]
                            )
                        }

                        if hasCustomSelectedIcon && iconSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            iconGroupSection(
                                title: "Current Custom Icon",
                                options: [CategoryIconOption(symbolName: iconName, label: iconName)]
                            )
                        }

                        if filteredGroups.isEmpty && customSymbolMatch == nil {
                            VStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Text("No matching icons")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Text("Try another keyword or enter an exact SF Symbol name (e.g. atom, rocket, wrench).")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else {
                            ForEach(filteredGroups) { group in
                                iconGroupSection(title: group.title, options: group.icons)
                            }
                        }
                    }
                    .padding(10)
                }
                .frame(height: 230)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                )
            }

            // Sheet Actions
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(isEditing ? "Save" : "Create", action: onSave)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .onAppear {
            syncPickerColor(to: resolvedColor)
            isNameFieldFocused = true
        }
        .onChange(of: pickerColor) { _, newValue in
            guard !isSyncingPickerColor else { return }
            customColorHex = newValue.toHex()
        }
    }

    private func syncPickerColor(to color: Color) {
        isSyncingPickerColor = true
        pickerColor = color
        Task { @MainActor in
            isSyncingPickerColor = false
        }
    }

    private func iconGroupSection(title: String, options: [CategoryIconOption]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: gridColumns, spacing: 6) {
                ForEach(options) { option in
                    let isSelected = iconName == option.symbolName
                    Button {
                        iconName = option.symbolName
                    } label: {
                        Image(systemName: option.symbolName)
                            .font(.body)
                            .imageScale(.medium)
                            .symbolVariant(.none)
                            .foregroundStyle(isSelected ? resolvedColor : .primary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(
                                isSelected ? resolvedColor.opacity(0.18) : Color.secondary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(isSelected ? resolvedColor : Color.clear, lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(option.label)
                    .accessibilityLabel(option.label)
                }
            }
        }
    }
}
