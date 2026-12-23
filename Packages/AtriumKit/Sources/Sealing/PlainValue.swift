import Foundation

/// A value as SQLite stores it, in one of its five storage classes.
///
/// A sealed value keeps its storage class, so it opens as exactly what was sealed: an integer stays an
/// integer, and text never comes back as a blob.
public enum PlainValue: Hashable, Sendable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)
}
