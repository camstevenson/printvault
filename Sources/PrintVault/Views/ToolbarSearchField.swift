import AppKit
import SwiftUI

// MARK: - Search Field Focus Controller

@MainActor
final class ToolbarSearchFocusController {
    fileprivate weak var searchField: NSSearchField?

    func focus() {
        guard let field = searchField, let window = field.window else { return }
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }
}

// MARK: - Native AppKit NSSearchField for Detail Toolbar

struct ToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    var prompt: String = "Search"
    var controller: ToolbarSearchFocusController
    var onExitSearch: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.bezelStyle = .roundedBezel
        field.controlSize = .regular
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.focusRingType = .default
        field.delegate = context.coordinator
        field.stringValue = text
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controller.searchField = field
        return field
    }

    func updateNSView(_ nsView: NSSearchField, context: Context) {
        context.coordinator.parent = self
        controller.searchField = nsView
        if nsView.placeholderString != prompt {
            nsView.placeholderString = prompt
        }
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: ToolbarSearchField

        init(parent: ToolbarSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSSearchField else { return }
            let nextValue = field.stringValue
            if parent.text != nextValue {
                parent.text = nextValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if let field = control as? NSSearchField, !field.stringValue.isEmpty {
                    field.stringValue = ""
                    if !parent.text.isEmpty {
                        parent.text = ""
                    }
                    return true
                }
                parent.onExitSearch()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                parent.onExitSearch()
                return true
            }
            return false
        }
    }
}
