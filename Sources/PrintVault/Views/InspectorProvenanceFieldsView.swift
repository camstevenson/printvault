import SwiftUI

struct InspectorProvenanceFieldsView: View {
    @Binding var sourceURLDraft: String
    @Binding var designerDraft: String
    @Binding var licenseDraft: String
    var labelWidth: CGFloat = 92
    var onCommit: () -> Void = {}

    private enum Field: Hashable {
        case sourceURL
        case designer
        case license
    }

    @FocusState private var focusedField: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Source URL")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth, alignment: .trailing)

                TextField(
                    "Source URL",
                    text: $sourceURLDraft,
                    prompt: Text("https://printables.com/model/…")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .focused($focusedField, equals: .sourceURL)
                .onSubmit(onCommit)
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Designer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth, alignment: .trailing)

                TextField(
                    "Designer",
                    text: $designerDraft,
                    prompt: Text("Creator or handle")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .focused($focusedField, equals: .designer)
                .onSubmit(onCommit)
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("License")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth, alignment: .trailing)

                HStack(spacing: 4) {
                    TextField(
                        "License",
                        text: $licenseDraft,
                        prompt: Text("e.g. CC BY 4.0")
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($focusedField, equals: .license)
                    .onSubmit(onCommit)

                    Menu("Choose Common License", systemImage: "chevron.down.circle") {
                        ForEach(DownloadProvenanceService.commonLicenses, id: \.self) { preset in
                            Button(preset) {
                                licenseDraft = preset
                                onCommit()
                            }
                        }
                        if !licenseDraft.isEmpty {
                            Divider()
                            Button("Clear License", role: .destructive, action: clearLicense)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Choose a common 3D printing license")
                }
            }
        }
        .onChange(of: focusedField) { previous, current in
            if previous != nil && current != previous {
                onCommit()
            }
        }
    }

    private func clearLicense() {
        licenseDraft = ""
        onCommit()
    }
}
