import Foundation

public enum ModelDeletionScope: Equatable {
    case single
    case group(title: String)
    case multiple
}
