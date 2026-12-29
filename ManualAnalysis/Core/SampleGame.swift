import Foundation

/// A game to try the app on before your own are in: Morphy's Opera Game (Paris, 1858),
/// long in the public domain. Offered on the welcome screen only while the library is
/// empty; it is an ordinary game once imported and can be deleted like any other.
enum SampleGame {
    /// The name the importer treats as "you" (lowercased, as it compares names), so the
    /// game opens from White's side.
    static let player = "paul morphy"

    static let pgn = """
        [Event "A night at the opera"]
        [Site "Paris"]
        [Date "1858.??.??"]
        [Round "?"]
        [White "Paul Morphy"]
        [Black "Duke Karl and Count Isouard"]
        [Result "1-0"]

        1. e4 e5 2. Nf3 d6 3. d4 Bg4 4. dxe5 Bxf3 5. Qxf3 dxe5 6. Bc4 Nf6 7. Qb3 Qe7
        8. Nc3 c6 9. Bg5 b5 10. Nxb5 cxb5 11. Bxb5+ Nbd7 12. O-O-O Rd8 13. Rxd7 Rxd7
        14. Rd1 Qe6 15. Bxd7+ Nxd7 16. Qb8+ Nxb8 17. Rd8# 1-0
        """
}
