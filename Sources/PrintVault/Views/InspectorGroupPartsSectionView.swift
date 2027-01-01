import SwiftUI
import SwiftData

/// Multi-part group switcher shown inside the inspector with per-part print status indicators,
/// overall print progress summary, and sorting so parts can be sliced and printed in order.
struct InspectorGroupPartsSectionView: View {
    @Environment(\.modelContext) private var modelContext

    let group: ModelGroup
    let selectedFilePath: String
    let defaultSlicerName: String
    let onSelectPart: (PrintFileItem) -> Void
    let onOpenGroup: (() -> Void)?
    let onSliceParts: ([PrintFileItem]) -> Void
    let onRequestDeleteGroup: ((ModelGroup) -> Void)?

    @AppStorage("PrintVault.Inspector.GroupPartsSortOrder")
    private var sortOrder: GroupPartsSortOrder = .unprintedFirst

    var body: some View {
        let summary = GroupPrintStatusSummary(items: group.items)
        let sortedParts = sortOrder.sort(group.items)

        VStack(alignment: .leading, spacing: 8) {
            headerRow(sortedParts: sortedParts)
            summaryAndSortRow(summary: summary)
            progressBar(summary: summary)
            partsList(sortedParts: sortedParts)
        }
    }

    private func headerRow(sortedParts: [PrintFileItem]) -> some View {
        HStack(spacing: 6) {
            Label("\(group.title) (\(group.items.count))", systemImage: "square.stack.3d.up")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Spacer(minLength: 4)

            if let onOpenGroup {
                Button("Open", action: onOpenGroup)
                    .controlSize(.mini)
                    .help("Open all parts of \(group.title) in the browser")
            }

            Button {
                onSliceParts(sortedParts)
            } label: {
                Label("Slice All", systemImage: "paperplane.fill")
            }
            .controlSize(.mini)
            .help("Send all \(group.items.count) parts to \(defaultSlicerName)")

            if let onRequestDeleteGroup {
                Button(role: .destructive) {
                    onRequestDeleteGroup(group)
                } label: {
                    Label("Delete Group", systemImage: "trash")
                        .labelStyle(.iconOnly)
                }
                .controlSize(.mini)
                .help("Delete all \(group.items.count) models in \(group.title)…")
            }
        }
    }

    private func summaryAndSortRow(summary: GroupPrintStatusSummary) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 8) {
                statusCountChip(
                    status: .printed,
                    count: summary.printedCount,
                    isEmphasized: summary.printedCount > 0
                )
                statusCountChip(
                    status: .queued,
                    count: summary.queuedCount,
                    isEmphasized: summary.queuedCount > 0
                )
                if summary.failedCount > 0 {
                    statusCountChip(
                        status: .failed,
                        count: summary.failedCount,
                        isEmphasized: true
                    )
                }
                statusCountChip(
                    status: .unprinted,
                    count: summary.unprintedCount,
                    isEmphasized: summary.unprintedCount > 0
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Print progress: \(summary.accessibilityDescription)")
            .help(summary.accessibilityDescription)

            Spacer(minLength: 4)

            Menu {
                Picker("Sort Parts", selection: $sortOrder) {
                    ForEach(GroupPartsSortOrder.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(sortOrder.shortLabel, systemImage: "arrow.up.arrow.down")
                    .font(.caption2.weight(.medium))
            }
            .menuStyle(.borderlessButton)
            .controlSize(.mini)
            .fixedSize()
            .help("Sort parts: \(sortOrder.label)")
            .accessibilityLabel("Sort parts, currently \(sortOrder.label)")
        }
    }

    private func statusCountChip(
        status: PrintStatus,
        count: Int,
        isEmphasized: Bool
    ) -> some View {
        HStack(spacing: 3) {
            Image(systemName: status.systemImage)
                .symbolVariant(status == .unprinted ? .none : .fill)
                .font(.caption2)
                .foregroundStyle(isEmphasized ? AnyShapeStyle(status.color) : AnyShapeStyle(.tertiary))
            Text("\(count)")
                .font(.caption2.monospacedDigit().weight(isEmphasized ? .medium : .regular))
                .foregroundStyle(isEmphasized ? .secondary : .tertiary)
        }
    }

    private func progressBar(summary: GroupPrintStatusSummary) -> some View {
        GeometryReader { proxy in
            let width = max(0, proxy.size.width)
            let printedWidth = width * summary.printedFraction
            let queuedWidth = width * summary.queuedFraction
            let failedWidth = width * summary.failedFraction

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))

                HStack(spacing: 0) {
                    if printedWidth > 0 {
                        Rectangle()
                            .fill(PrintStatus.printed.color)
                            .frame(width: printedWidth)
                    }
                    if queuedWidth > 0 {
                        Rectangle()
                            .fill(PrintStatus.queued.color)
                            .frame(width: queuedWidth)
                    }
                    if failedWidth > 0 {
                        Rectangle()
                            .fill(PrintStatus.failed.color)
                            .frame(width: failedWidth)
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 3.5)
        .accessibilityHidden(true)
        .help(summary.accessibilityDescription)
    }

    private func partsList(sortedParts: [PrintFileItem]) -> some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if sortOrder.groupsByStatus {
                        let sections = sortOrder.statusSections(from: group.items)
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            statusSectionHeader(
                                status: section.status,
                                count: section.items.count,
                                isFirst: index == 0
                            )
                            ForEach(section.items, id: \.filePath) { part in
                                partRow(part)
                                    .id(part.filePath)
                            }
                        }
                    } else {
                        ForEach(sortedParts, id: \.filePath) { part in
                            partRow(part)
                                .id(part.filePath)
                        }
                    }
                }
            }
            .frame(maxHeight: group.items.count > 4 ? 172 : nil)
            .onChange(of: selectedFilePath) { _, newPath in
                withAnimation(.easeOut(duration: 0.15)) {
                    scrollProxy.scrollTo(newPath)
                }
            }
        }
    }

    private func statusSectionHeader(status: PrintStatus, count: Int, isFirst: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: status.systemImage)
                .symbolVariant(status == .unprinted ? .none : .fill)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(status.color)
            Text(status.label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("(\(count))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, isFirst ? 0 : 6)
        .padding(.bottom, 1)
    }

    private func partRow(_ part: PrintFileItem) -> some View {
        InspectorGroupPartRowView(
            part: part,
            isSelected: part.filePath == selectedFilePath,
            defaultSlicerName: defaultSlicerName,
            onSelect: { onSelectPart(part) },
            onSetStatus: { newStatus in
                updatePrintStatus(for: part, to: newStatus)
            },
            onSendToSlicer: {
                onSliceParts([part])
            }
        )
    }

    private func updatePrintStatus(for part: PrintFileItem, to status: PrintStatus) {
        guard part.printStatus != status else { return }
        part.printStatus = status
        try? modelContext.save()
    }
}
