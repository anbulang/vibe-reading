import Foundation

struct LibrarySearch: Sendable {
    private let terms: [String]
    var isEmpty: Bool { terms.isEmpty }

    init(_ text: String) {
        terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func filter(_ books: [ShelfBook]) -> [ShelfBook] {
        guard !isEmpty else { return books }
        return books.filter { book in
            terms.allSatisfy {
                book.title.range(of: $0, options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }
}
