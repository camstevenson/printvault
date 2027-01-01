import SwiftUI
import AppKit

/// A single part row inside the inspector's multi-part group switcher, showing its print status
/// indicator (with inline quick-status menu), format badge, and file size.
struct InspectorGroupPartRowView: View {
    @Bindable var part: PrintFileItem
    let isSelected: Bool
    let defaultSlicerName: String
    let onSelect: () -> Void
    let onSetStatus: (PrintStatus) -> Void
    let onSendToSlicer: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            statusMenu
            selectionButton
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.45) : .clear,
                    lineWidth: 1
                )
        )
        .contextMenu {
            rowContextMenu
        }
    }

    private var statusMenu: some View {
        Menu {
            ForEach(PrintStatus.allCases) { status in
                Button {
                    onSetStatus(status)
                } label: {
                    if part.printStatus == status {
                        Label(status.label, systemImage: "checkmark")
                    } else {
                        Label(status.label, systemImage: status.systemImage)
                    }
                }
            }
        } label: {
            Image(systemName: part.printStatus.systemImage)
                .symbolVariant(part.printStatus == .unprinted ? .none : .fill)
                .font(.caption)
                .foregroundStyle(part.printStatus.color)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(part.displayTitle) print status: \(part.printStatus.label)")
        .help("Status: \(part.printStatus.label) — Click to change")
    }

    private var selectionButton: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Text(part.displayTitle)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(titleForegroundStyle)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text(part.format.badgeText)
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(part.format.badgeColor.opacity(0.8))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())

                Text(part.formattedFileSize)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(part.displayTitle), \(part.printStatus.label), \(part.format.badgeText), \(part.formattedFileSize)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var titleForegroundStyle: AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(.primary)
        }
        if part.printStatus == .printed {
            return AnyShapeStyle(.secondary)
        }
        return AnyShapeStyle(.primary.opacity(0.85))
    }

    @ViewBuilder
    private var rowContextMenu: some View {
        Button {
            onSendToSlicer()
        } label: {
            Label("Send to \(defaultSlicerName)", systemImage: "paperplane.fill")
        }

        Menu("Set Print Status") {
            ForEach(PrintStatus.allCases) { status in
                Button {
                    onSetStatus(status)
                } label: {
                    Label(status.label, systemImage: status.systemImage)
                }
            }
        }

        Divider()

        Button {
            NSWorkspace.shared.activateFileViewerSelecting([part.fileURL])
        } label: {
            Label("Reveal in Finder", systemImage: "folder")
        }
    }
}
