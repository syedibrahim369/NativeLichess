import Foundation

// MARK: - Basic types

public enum PieceColor: Int, Sendable, Hashable, CaseIterable {
    case white, black

    public var opposite: PieceColor { self == .white ? .black : .white }
    public var name: String { self == .white ? "white" : "black" }

    public init?(name: String) {
        switch name.lowercased() {
        case "white", "w": self = .white
        case "black", "b": self = .black
        default: return nil
        }
    }
}

public enum PieceKind: Int, Sendable, Hashable, CaseIterable {
    case pawn, knight, bishop, rook, queen, king

    public static let promotionKinds: [PieceKind] = [.queen, .knight, .rook, .bishop]

    public var letter: Character {
        switch self {
        case .pawn: return "p"
        case .knight: return "n"
        case .bishop: return "b"
        case .rook: return "r"
        case .queen: return "q"
        case .king: return "k"
        }
    }

    public var sanLetter: String { self == .pawn ? "" : String(letter).uppercased() }

    public init?(letter: Character) {
        switch letter.lowercased() {
        case "p": self = .pawn
        case "n": self = .knight
        case "b": self = .bishop
        case "r": self = .rook
        case "q": self = .queen
        case "k": self = .king
        default: return nil
        }
    }
}

public struct Piece: Hashable, Sendable {
    public let kind: PieceKind
    public let color: PieceColor

    public init(_ kind: PieceKind, _ color: PieceColor) {
        self.kind = kind
        self.color = color
    }

    public var fenChar: Character {
        color == .white ? Character(String(kind.letter).uppercased()) : kind.letter
    }
}

/// Squares are 0...63 with a1 = 0, b1 = 1, ..., h8 = 63.
public typealias Square = Int

public enum Sq {
    public static func file(_ s: Square) -> Int { s & 7 }
    public static func rank(_ s: Square) -> Int { s >> 3 }

    public static func make(_ file: Int, _ rank: Int) -> Square? {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        return rank * 8 + file
    }

    public static func name(_ s: Square) -> String {
        let files = Array("abcdefgh")
        return "\(files[file(s)])\(rank(s) + 1)"
    }

    public static func parse<S: StringProtocol>(_ str: S) -> Square? {
        let chars = Array(str)
        guard chars.count == 2,
              let fa = chars[0].asciiValue, let ra = chars[1].asciiValue,
              (97...104).contains(fa), (49...56).contains(ra) else { return nil }
        return Int(ra - 49) * 8 + Int(fa - 97)
    }

    public static func isLight(_ s: Square) -> Bool { (file(s) + rank(s)) % 2 == 1 }
}

public struct Move: Hashable, Sendable {
    public let from: Square
    public let to: Square
    public let promotion: PieceKind?

    public init(from: Square, to: Square, promotion: PieceKind? = nil) {
        self.from = from
        self.to = to
        self.promotion = promotion
    }

    public var uci: String {
        Sq.name(from) + Sq.name(to) + (promotion.map { String($0.letter) } ?? "")
    }

    /// Parses a UCI string without checking legality (useful for highlighting).
    public init?(uciUnchecked uci: String) {
        let chars = Array(uci)
        guard chars.count >= 4,
              let f = Sq.parse(String(chars[0..<2])),
              let t = Sq.parse(String(chars[2..<4])) else { return nil }
        self.init(from: f, to: t, promotion: chars.count > 4 ? PieceKind(letter: chars[4]) : nil)
    }
}

public struct CastlingRights: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let whiteKing = CastlingRights(rawValue: 1)
    public static let whiteQueen = CastlingRights(rawValue: 2)
    public static let blackKing = CastlingRights(rawValue: 4)
    public static let blackQueen = CastlingRights(rawValue: 8)
    public static let all: CastlingRights = [.whiteKing, .whiteQueen, .blackKing, .blackQueen]
}

public enum FENError: Error { case invalid(String) }

public enum Outcome: Hashable, Sendable {
    case checkmate(winner: PieceColor)
    case stalemate
    case insufficientMaterial
    case fiftyMoveRule

    public var description: String {
        switch self {
        case .checkmate(let w): return "Checkmate — \(w == .white ? "White" : "Black") wins"
        case .stalemate: return "Stalemate — draw"
        case .insufficientMaterial: return "Insufficient material — draw"
        case .fiftyMoveRule: return "Fifty-move rule — draw"
        }
    }
}

// MARK: - Position

public struct Position: Hashable, Sendable {
    public var board: [Piece?]
    public var turn: PieceColor
    public var castling: CastlingRights
    public var epSquare: Square?
    public var halfmoveClock: Int
    public var fullmoveNumber: Int
    /// Chess960 (Fischer Random): castling is encoded as king-takes-rook and the rooks
    /// may start on any file. Set automatically when the FEN needs it.
    public var chess960 = false
    /// The file of the castling rook for each right: white king side, white queen side,
    /// black king side, black queen side.
    public var rookFiles: [Int] = [7, 0, 7, 0]

    static let allRights: [CastlingRights] = [.whiteKing, .whiteQueen, .blackKing, .blackQueen]

    static func rightIndex(_ r: CastlingRights) -> Int {
        switch r {
        case .whiteKing: return 0
        case .whiteQueen: return 1
        case .blackKing: return 2
        default: return 3
        }
    }

    static func right(_ color: PieceColor, kingSide: Bool) -> CastlingRights {
        switch (color, kingSide) {
        case (.white, true): return .whiteKing
        case (.white, false): return .whiteQueen
        case (.black, true): return .blackKing
        case (.black, false): return .blackQueen
        }
    }

    /// The square of the rook that castles for `right`.
    public func castlingRookSquare(_ r: CastlingRights) -> Square {
        let rank = (r == .whiteKing || r == .whiteQueen) ? 0 : 7
        return rank * 8 + rookFiles[Self.rightIndex(r)]
    }

    /// For a castling move: which side, and the castling rook's square.
    public func castlingSide(of m: Move) -> (kingSide: Bool, rook: Square)? {
        guard let k = board[m.from], k.kind == .king, Sq.rank(m.to) == Sq.rank(m.from) else { return nil }
        if chess960 {
            guard let r = board[m.to], r.kind == .rook, r.color == k.color else { return nil }
            return (m.to > m.from, m.to)
        }
        guard abs(Sq.file(m.to) - Sq.file(m.from)) == 2 else { return nil }
        let kingSide = m.to > m.from
        return (kingSide, castlingRookSquare(Self.right(k.color, kingSide: kingSide)))
    }

    /// Chess960 starting position number `n` (0...959) in the standard numbering;
    /// 518 is the classical setup.
    public static func chess960(_ number: Int) -> Position {
        var n = ((number % 960) + 960) % 960
        var rank = [PieceKind?](repeating: nil, count: 8)
        rank[(n % 4) * 2 + 1] = .bishop; n /= 4
        rank[(n % 4) * 2] = .bishop; n /= 4
        func empties() -> [Int] { (0..<8).filter { rank[$0] == nil } }
        rank[empties()[n % 6]] = .queen; n /= 6
        let knightPairs = [(0, 1), (0, 2), (0, 3), (0, 4), (1, 2), (1, 3), (1, 4), (2, 3), (2, 4), (3, 4)]
        let free = empties()
        rank[free[knightPairs[n].0]] = .knight
        rank[free[knightPairs[n].1]] = .knight
        let rest = empties()
        rank[rest[0]] = .rook; rank[rest[1]] = .king; rank[rest[2]] = .rook
        let back = String(rank.map { $0!.letter })
        let fen = "\(back)/pppppppp/8/8/8/8/PPPPPPPP/\(back.uppercased()) w KQkq - 0 1"
        return try! Position(fen: fen, chess960: true)
    }

    public static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    public static let start: Position = try! Position(fen: startFEN)

    public init(fen: String, chess960: Bool = false) throws {
        let parts = fen.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", omittingEmptySubsequences: true)
        guard let placement = parts.first else { throw FENError.invalid(fen) }
        var board = [Piece?](repeating: nil, count: 64)
        let ranks = placement.split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count >= 8 else { throw FENError.invalid(fen) }
        for (i, rankStr) in ranks.prefix(8).enumerated() {
            let rank = 7 - i
            var file = 0
            for ch in rankStr {
                if let d = ch.wholeNumberValue {
                    file += d
                } else if ch == "~" || ch == "[" || ch == "]" {
                    continue
                } else if let kind = PieceKind(letter: ch) {
                    guard file < 8 else { throw FENError.invalid(fen) }
                    board[rank * 8 + file] = Piece(kind, ch.isUppercase ? .white : .black)
                    file += 1
                } else {
                    break // e.g. crazyhouse pockets
                }
            }
        }
        self.board = board
        self.turn = parts.count > 1 && parts[1] == "b" ? .black : .white
        // Castling: KQkq means the outermost rook on that side; file letters (Shredder-FEN
        // and X-FEN) name the rook. Rights the board can't support are dropped.
        var c: CastlingRights = []
        var files = [7, 0, 7, 0]
        var is960 = chess960
        if parts.count > 2 {
            for ch in parts[2] where ch != "-" {
                let color: PieceColor = ch.isUppercase ? .white : .black
                let rank = color == .white ? 0 : 7
                guard let kingFile = (0..<8).first(where: { board[rank * 8 + $0] == Piece(.king, color) }) else { continue }
                let rookFiles = (0..<8).filter { board[rank * 8 + $0] == Piece(.rook, color) }
                var file: Int?
                var kingSide = true
                switch ch {
                case "K", "k":
                    file = rookFiles.filter { $0 > kingFile }.max()
                case "Q", "q":
                    file = rookFiles.filter { $0 < kingFile }.min()
                    kingSide = false
                default:
                    if let a = Character(ch.lowercased()).asciiValue, (97...104).contains(a) {
                        let f = Int(a) - 97
                        if rookFiles.contains(f) { file = f; kingSide = f > kingFile }
                        is960 = true
                    }
                }
                guard let file else { continue }
                let right = Self.right(color, kingSide: kingSide)
                c.insert(right)
                files[Self.rightIndex(right)] = file
                if kingFile != 4 || file != (kingSide ? 7 : 0) { is960 = true }
            }
        }
        self.castling = c
        self.rookFiles = files
        self.chess960 = is960
        self.epSquare = parts.count > 3 ? Sq.parse(parts[3]) : nil
        self.halfmoveClock = parts.count > 4 ? Int(parts[4]) ?? 0 : 0
        self.fullmoveNumber = parts.count > 5 ? max(1, Int(parts[5]) ?? 1) : 1
    }

    public subscript(_ sq: Square) -> Piece? { board[sq] }

    public var fen: String {
        var rows: [String] = []
        for r in stride(from: 7, through: 0, by: -1) {
            var row = ""
            var empty = 0
            for f in 0..<8 {
                if let p = board[r * 8 + f] {
                    if empty > 0 { row += String(empty); empty = 0 }
                    row.append(p.fenChar)
                } else {
                    empty += 1
                }
            }
            if empty > 0 { row += String(empty) }
            rows.append(row)
        }
        // X-FEN: KQkq unless another rook stands further out on that side, then the file.
        var c = ""
        for right in Self.allRights where castling.contains(right) {
            let white = right == .whiteKing || right == .whiteQueen
            let kingSide = right == .whiteKing || right == .blackKing
            let file = rookFiles[Self.rightIndex(right)]
            var letter = kingSide ? "K" : "Q"
            if chess960 {
                let rank = white ? 0 : 7
                let color: PieceColor = white ? .white : .black
                let outer = (0..<8).contains { f in
                    board[rank * 8 + f] == Piece(.rook, color) && (kingSide ? f > file : f < file)
                }
                if outer { letter = String(Array("ABCDEFGH")[file]) }
            }
            c += white ? letter : letter.lowercased()
        }
        if c.isEmpty { c = "-" }
        var ep = "-"
        if let e = epSquare, epCapturePossible(e) { ep = Sq.name(e) }
        return "\(rows.joined(separator: "/")) \(turn == .white ? "w" : "b") \(c) \(ep) \(halfmoveClock) \(fullmoveNumber)"
    }

    private func epCapturePossible(_ e: Square) -> Bool {
        let pawnRank = Sq.rank(e) + (turn == .white ? -1 : 1)
        for df in [-1, 1] {
            if let s = Sq.make(Sq.file(e) + df, pawnRank), board[s] == Piece(.pawn, turn) { return true }
        }
        return false
    }

    public func kingSquare(_ color: PieceColor) -> Square? {
        board.firstIndex(of: Piece(.king, color))
    }

    // MARK: Attacks

    static let knightDeltas = [(1, 2), (2, 1), (2, -1), (1, -2), (-1, -2), (-2, -1), (-2, 1), (-1, 2)]
    static let kingDeltas = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
    static let bishopDirs = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
    static let rookDirs = [(1, 0), (-1, 0), (0, 1), (0, -1)]

    public func isAttacked(_ sq: Square, by color: PieceColor) -> Bool {
        let f = Sq.file(sq), r = Sq.rank(sq)
        let pawnRank = color == .white ? r - 1 : r + 1
        for df in [-1, 1] {
            if let s = Sq.make(f + df, pawnRank), board[s] == Piece(.pawn, color) { return true }
        }
        for (df, dr) in Self.knightDeltas {
            if let s = Sq.make(f + df, r + dr), board[s] == Piece(.knight, color) { return true }
        }
        for (df, dr) in Self.kingDeltas {
            if let s = Sq.make(f + df, r + dr), board[s] == Piece(.king, color) { return true }
        }
        for (df, dr) in Self.bishopDirs {
            var x = f + df, y = r + dr
            while let s = Sq.make(x, y) {
                if let p = board[s] {
                    if p.color == color && (p.kind == .bishop || p.kind == .queen) { return true }
                    break
                }
                x += df; y += dr
            }
        }
        for (df, dr) in Self.rookDirs {
            var x = f + df, y = r + dr
            while let s = Sq.make(x, y) {
                if let p = board[s] {
                    if p.color == color && (p.kind == .rook || p.kind == .queen) { return true }
                    break
                }
                x += df; y += dr
            }
        }
        return false
    }

    public var isCheck: Bool {
        guard let k = kingSquare(turn) else { return false }
        return isAttacked(k, by: turn.opposite)
    }

    // MARK: Move generation

    func pseudoLegalMoves(from sq: Square) -> [Move] {
        guard let piece = board[sq], piece.color == turn else { return [] }
        var moves: [Move] = []
        let f = Sq.file(sq), r = Sq.rank(sq)
        let us = piece.color

        func addSliding(_ dirs: [(Int, Int)]) {
            for (df, dr) in dirs {
                var x = f + df, y = r + dr
                while let t = Sq.make(x, y) {
                    if let p = board[t] {
                        if p.color != us { moves.append(Move(from: sq, to: t)) }
                        break
                    }
                    moves.append(Move(from: sq, to: t))
                    x += df; y += dr
                }
            }
        }

        switch piece.kind {
        case .pawn:
            let dir = us == .white ? 1 : -1
            let startRank = us == .white ? 1 : 6
            let promoRank = us == .white ? 7 : 0
            func add(_ to: Square) {
                if Sq.rank(to) == promoRank {
                    for k in PieceKind.promotionKinds { moves.append(Move(from: sq, to: to, promotion: k)) }
                } else {
                    moves.append(Move(from: sq, to: to))
                }
            }
            if let one = Sq.make(f, r + dir), board[one] == nil {
                add(one)
                if r == startRank, let two = Sq.make(f, r + 2 * dir), board[two] == nil {
                    moves.append(Move(from: sq, to: two))
                }
            }
            for df in [-1, 1] {
                guard let t = Sq.make(f + df, r + dir) else { continue }
                if let p = board[t], p.color != us {
                    add(t)
                } else if t == epSquare, board[t] == nil {
                    moves.append(Move(from: sq, to: t))
                }
            }
        case .knight:
            for (df, dr) in Self.knightDeltas {
                if let t = Sq.make(f + df, r + dr), board[t]?.color != us { moves.append(Move(from: sq, to: t)) }
            }
        case .bishop:
            addSliding(Self.bishopDirs)
        case .rook:
            addSliding(Self.rookDirs)
        case .queen:
            addSliding(Self.bishopDirs + Self.rookDirs)
        case .king:
            for (df, dr) in Self.kingDeltas {
                if let t = Sq.make(f + df, r + dr), board[t]?.color != us { moves.append(Move(from: sq, to: t)) }
            }
            // Castling, standard and Chess960: the king ends on the g or c file and the rook
            // next to it. Every square either piece crosses must be empty (apart from the two
            // of them), and the king may not start in, cross or land on an attacked square.
            let backRank = us == .white ? 0 : 7
            if r == backRank {
                let them = us.opposite
                for kingSide in [true, false] {
                    let right = Self.right(us, kingSide: kingSide)
                    guard castling.contains(right) else { continue }
                    let rookSq = castlingRookSquare(right)
                    guard board[rookSq] == Piece(.rook, us), kingSide ? rookSq > sq : rookSq < sq else { continue }
                    let kingDest = backRank * 8 + (kingSide ? 6 : 2)
                    let rookDest = backRank * 8 + (kingSide ? 5 : 3)
                    let lo = min(sq, kingDest, rookSq, rookDest), hi = max(sq, kingDest, rookSq, rookDest)
                    guard (lo...hi).allSatisfy({ $0 == sq || $0 == rookSq || board[$0] == nil }) else { continue }
                    let step = kingDest >= sq ? 1 : -1
                    guard !stride(from: sq, through: kingDest, by: step).contains(where: { isAttacked($0, by: them) }) else { continue }
                    moves.append(chess960 ? Move(from: sq, to: rookSq) : Move(from: sq, to: kingDest))
                }
            }
        }
        return moves
    }

    public func legalMoves(from sq: Square) -> [Move] {
        pseudoLegalMoves(from: sq).filter { isLegalAfter($0) }
    }

    public func legalMoves() -> [Move] {
        var all: [Move] = []
        for sq in 0..<64 where board[sq]?.color == turn {
            all.append(contentsOf: legalMoves(from: sq))
        }
        return all
    }

    public var hasLegalMoves: Bool {
        for sq in 0..<64 where board[sq]?.color == turn {
            if pseudoLegalMoves(from: sq).contains(where: { isLegalAfter($0) }) { return true }
        }
        return false
    }

    private func isLegalAfter(_ m: Move) -> Bool {
        let p = applying(m)
        guard let k = p.kingSquare(turn) else { return true }
        return !p.isAttacked(k, by: turn.opposite)
    }

    /// Squares a piece could be premoved to while it is the opponent's turn: its moves as if it
    /// were its side's turn, plus pawn diagonals (the opponent may move a piece there).
    public func premoveDestinations(from sq: Square) -> [Square] {
        guard let piece = board[sq] else { return [] }
        var p = self
        p.turn = piece.color
        p.epSquare = nil
        var targets = Set(p.pseudoLegalMoves(from: sq).map(\.to))
        if piece.kind == .pawn {
            let dir = piece.color == .white ? 1 : -1
            for df in [-1, 1] {
                if let t = Sq.make(Sq.file(sq) + df, Sq.rank(sq) + dir), board[t]?.color != piece.color {
                    targets.insert(t)
                }
            }
        }
        return Array(targets)
    }

    public func isLegal(_ m: Move) -> Bool {
        legalMoves(from: m.from).contains(m)
    }

    public func isCapture(_ m: Move) -> Bool {
        if castlingSide(of: m) != nil { return false }
        if board[m.to] != nil { return true }
        if let p = board[m.from], p.kind == .pawn, Sq.file(m.from) != Sq.file(m.to) { return true }
        return false
    }

    // MARK: Applying moves

    public func applying(_ m: Move) -> Position {
        var p = self
        guard let piece = board[m.from] else { return p }
        if let castle = castlingSide(of: m) {
            let base = Sq.rank(m.from) * 8
            p.board[m.from] = nil
            p.board[castle.rook] = nil
            p.board[base + (castle.kingSide ? 6 : 2)] = piece
            p.board[base + (castle.kingSide ? 5 : 3)] = Piece(.rook, piece.color)
            p.castling.remove(piece.color == .white ? [.whiteKing, .whiteQueen] : [.blackKing, .blackQueen])
            p.epSquare = nil
            p.halfmoveClock = halfmoveClock + 1
            if turn == .black { p.fullmoveNumber += 1 }
            p.turn = turn.opposite
            return p
        }
        var capture = board[m.to] != nil
        p.board[m.from] = nil

        if piece.kind == .pawn, m.to == epSquare, Sq.file(m.from) != Sq.file(m.to), board[m.to] == nil {
            p.board[m.to + (piece.color == .white ? -8 : 8)] = nil
            capture = true
        }
        p.board[m.to] = m.promotion.map { Piece($0, piece.color) } ?? piece

        if piece.kind == .king {
            p.castling.remove(piece.color == .white ? [.whiteKing, .whiteQueen] : [.blackKing, .blackQueen])
        }
        for right in Self.allRights where p.castling.contains(right) {
            let rookSq = castlingRookSquare(right)
            if rookSq == m.from || rookSq == m.to { p.castling.remove(right) }
        }
        p.epSquare = (piece.kind == .pawn && abs(m.to - m.from) == 16) ? (m.from + m.to) / 2 : nil
        p.halfmoveClock = (piece.kind == .pawn || capture) ? 0 : halfmoveClock + 1
        if turn == .black { p.fullmoveNumber += 1 }
        p.turn = turn.opposite
        return p
    }

    // MARK: Notation

    /// Resolves a UCI move (including king-takes-rook castling notation) to a legal move.
    public func move(uci: String) -> Move? {
        guard var m = Move(uciUnchecked: uci) else { return nil }
        if let k = board[m.from], k.kind == .king {
            if chess960 {
                // Also accept the king's destination square ("e1g1") when that isn't a plain king move.
                if !isLegal(m), Sq.rank(m.to) == Sq.rank(m.from), Sq.file(m.to) == 6 || Sq.file(m.to) == 2 {
                    let right = Self.right(k.color, kingSide: Sq.file(m.to) == 6)
                    let castle = Move(from: m.from, to: castlingRookSquare(right))
                    if castling.contains(right), isLegal(castle) { return castle }
                }
            } else if let r = board[m.to], r.kind == .rook, r.color == k.color {
                m = Move(from: m.from, to: Sq.file(m.to) > Sq.file(m.from) ? m.from + 2 : m.from - 2)
            }
        }
        return isLegal(m) ? m : nil
    }

    /// Resolves a SAN move such as "Nf3", "exd5", "O-O", "e8=Q+".
    public func move(san: String) -> Move? {
        func norm(_ s: String) -> String {
            String(s.filter { !"+#!?=x:".contains($0) }).replacingOccurrences(of: "0", with: "O")
        }
        let target = norm(san)
        guard !target.isEmpty else { return nil }
        // Narrow by destination (or castling) first: building SAN for every legal move is
        // slow, which matters when parsing long PGN files.
        let legal = legalMoves()
        let candidates: [Move]
        if target.hasPrefix("O-O") {
            candidates = legal.filter { castlingSide(of: $0) != nil }
        } else {
            let c = Array(target)
            var dest: Square?
            var k = c.count - 2
            while k >= 0, dest == nil {
                if let f = "abcdefgh".firstIndex(of: c[k]), let r = c[k + 1].wholeNumberValue, (1...8).contains(r) {
                    dest = Sq.make("abcdefgh".distance(from: "abcdefgh".startIndex, to: f), r - 1)
                }
                k -= 1
            }
            guard let dest else { return nil }
            candidates = legal.filter { $0.to == dest && castlingSide(of: $0) == nil }
        }
        if candidates.count == 1 {
            // Still confirm the piece letter/pawn file matches, cheaply via SAN of one move.
            return norm(self.san(candidates[0], withSuffix: false)) == target ? candidates[0] : nil
        }
        return candidates.first { norm(self.san($0, withSuffix: false)) == target }
    }

    public func san(_ m: Move, withSuffix: Bool = true) -> String {
        guard let piece = board[m.from] else { return m.uci }
        var s = ""
        if let castle = castlingSide(of: m) {
            s = castle.kingSide ? "O-O" : "O-O-O"
        } else if piece.kind == .pawn {
            if isCapture(m) {
                s += String(Array("abcdefgh")[Sq.file(m.from)]) + "x"
            }
            s += Sq.name(m.to)
            if let promo = m.promotion { s += "=" + promo.sanLetter }
        } else {
            s += piece.kind.sanLetter
            let others = legalMoves().filter {
                $0.to == m.to && $0.from != m.from && board[$0.from]?.kind == piece.kind
            }
            if !others.isEmpty {
                let sameFile = others.contains { Sq.file($0.from) == Sq.file(m.from) }
                let sameRank = others.contains { Sq.rank($0.from) == Sq.rank(m.from) }
                let name = Array(Sq.name(m.from))
                if !sameFile { s.append(name[0]) }
                else if !sameRank { s.append(name[1]) }
                else { s += String(name) }
            }
            if isCapture(m) { s += "x" }
            s += Sq.name(m.to)
        }
        if withSuffix {
            let after = applying(m)
            if after.isCheck { s += after.hasLegalMoves ? "+" : "#" }
        }
        return s
    }

    // MARK: Game state

    public var isInsufficientMaterial: Bool {
        var minors: [(PieceKind, Bool)] = []
        for (i, p) in board.enumerated() {
            guard let p, p.kind != .king else { continue }
            switch p.kind {
            case .knight, .bishop: minors.append((p.kind, Sq.isLight(i)))
            default: return false
            }
        }
        if minors.count <= 1 { return true }
        // Only bishops, all on the same color complex.
        if minors.allSatisfy({ $0.0 == .bishop }) {
            let first = minors[0].1
            return minors.allSatisfy { $0.1 == first }
        }
        return false
    }

    public var outcome: Outcome? {
        if !hasLegalMoves {
            return isCheck ? .checkmate(winner: turn.opposite) : .stalemate
        }
        if isInsufficientMaterial { return .insufficientMaterial }
        if halfmoveClock >= 100 { return .fiftyMoveRule }
        return nil
    }

    public func perft(_ depth: Int) -> Int {
        if depth == 0 { return 1 }
        let moves = legalMoves()
        if depth == 1 { return moves.count }
        return moves.reduce(0) { $0 + applying($1).perft(depth - 1) }
    }
}

// MARK: - Game line (linear move list with cached positions)

public struct GameLine: Hashable, Sendable {
    public private(set) var positions: [Position]
    public private(set) var moves: [Move] = []
    public private(set) var sans: [String] = []

    public init(initial: Position = .start) {
        positions = [initial]
    }

    public var initial: Position { positions[0] }
    public var current: Position { positions[positions.count - 1] }
    public var count: Int { moves.count }

    public mutating func play(_ m: Move) {
        let p = current
        sans.append(p.san(m))
        moves.append(m)
        positions.append(p.applying(m))
    }

    @discardableResult
    public mutating func play(uci: String) -> Bool {
        guard let m = current.move(uci: uci) else { return false }
        play(m)
        return true
    }

    @discardableResult
    public mutating func play(san: String) -> Bool {
        guard let m = current.move(san: san) else { return false }
        play(m)
        return true
    }

    public mutating func truncate(to ply: Int) {
        guard ply < moves.count else { return }
        moves.removeSubrange(ply...)
        sans.removeSubrange(ply...)
        positions.removeSubrange((ply + 1)...)
    }

    /// Parses a space-separated SAN list or a PGN movetext (numbers, comments and results are skipped).
    public static func fromSAN(_ text: String, initial: Position = .start) -> GameLine {
        var line = GameLine(initial: initial)
        var cleaned = ""
        var depth = 0
        for ch in text {
            if ch == "{" || ch == "(" { depth += 1; continue }
            if ch == "}" || ch == ")" { depth = max(0, depth - 1); continue }
            if depth == 0 { cleaned.append(ch) }
        }
        for raw in cleaned.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" }) {
            var tok = String(raw)
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(tok) || tok.hasPrefix("$") { continue }
            if let dot = tok.lastIndex(of: ".") { tok = String(tok[tok.index(after: dot)...]) }
            if tok.isEmpty { continue }
            if !line.play(san: tok) { break }
        }
        return line
    }

    public static func fromUCI(_ moves: [String], initial: Position = .start) -> GameLine {
        var line = GameLine(initial: initial)
        for m in moves where !m.isEmpty {
            if !line.play(uci: m) { break }
        }
        return line
    }

    public func pgn(headers: [(String, String)] = []) -> String {
        var out = ""
        for (k, v) in headers { out += "[\(k) \"\(v)\"]\n" }
        var fenHeaderNeeded = initial.fen != Position.startFEN || initial.chess960
        if headers.contains(where: { $0.0 == "FEN" }) { fenHeaderNeeded = false }
        if initial.chess960, !headers.contains(where: { $0.0 == "Variant" }) { out += "[Variant \"Chess960\"]\n" }
        if fenHeaderNeeded { out += "[SetUp \"1\"]\n[FEN \"\(initial.fen)\"]\n" }
        if !out.isEmpty { out += "\n" }
        var parts: [String] = []
        var number = initial.fullmoveNumber
        var whiteToMove = initial.turn == .white
        for (i, san) in sans.enumerated() {
            if whiteToMove { parts.append("\(number). \(san)") }
            else if i == 0 { parts.append("\(number)... \(san)") }
            else { parts.append(san) }
            if !whiteToMove { number += 1 }
            whiteToMove.toggle()
        }
        parts.append("*")
        return out + parts.joined(separator: " ")
    }
}

// MARK: - PGN

/// One game read from a PGN file: its tags, main line and the comments after each move.
public struct PGNGame: Sendable {
    public var tags: [String: String] = [:]
    public var tagOrder: [String] = []
    public var line: GameLine
    /// Comment text keyed by ply: 0 is before the first move, n is after move n.
    public var comments: [Int: String] = [:]
    /// Clock times ("1:23:18") from [%clk] annotations, keyed by ply.
    public var clocks: [Int: String] = [:]

    public func tag(_ name: String) -> String? {
        guard let v = tags[name], !v.isEmpty, v != "?" else { return nil }
        return v
    }

    public var title: String? {
        guard let w = tag("White"), let b = tag("Black") else { return tag("Event") }
        return "\(w) vs \(b)"
    }
}

public enum PGN {
    /// Reads every game in a PGN text. Variations are skipped; comments, [%clk] times and
    /// FEN/Variant tags are honoured.
    public static func parse(_ text: String) -> [PGNGame] {
        var games: [PGNGame] = []
        var tags: [String: String] = [:]
        var order: [String] = []
        var movetext = ""
        func flush() {
            let trimmed = movetext.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tags.isEmpty || !trimmed.isEmpty {
                games.append(game(tags: tags, order: order, movetext: trimmed))
            }
            tags = [:]; order = []; movetext = ""
        }
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]"), let space = line.firstIndex(of: " ") {
                if !movetext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { flush() }
                let name = String(line[line.index(after: line.startIndex)..<space])
                var value = String(line[line.index(after: space)..<line.index(before: line.endIndex)])
                    .trimmingCharacters(in: .whitespaces)
                if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                }
                value = value.replacingOccurrences(of: "\\\"", with: "\"")
                if tags[name] == nil { order.append(name) }
                tags[name] = value
            } else if !line.hasPrefix("%") {
                movetext += line + "\n"
            }
        }
        flush()
        return games
    }

    static func game(tags: [String: String], order: [String], movetext: String) -> PGNGame {
        let is960 = (tags["Variant"] ?? "").lowercased().contains("960")
        var initial = Position.start
        if let fen = tags["FEN"], let p = try? Position(fen: fen, chess960: is960) {
            initial = p
        } else if is960 {
            initial.chess960 = true
        }
        var game = PGNGame(tags: tags, tagOrder: order, line: GameLine(initial: initial))
        var token = ""
        var stopped = false
        var chars = Array(movetext)
        chars.append(" ")
        var i = 0

        func addComment(_ text: String) {
            var t = text
            if let r = t.range(of: #"\[%clk\s+([0-9:.]+)\]"#, options: .regularExpression) {
                let clk = t[r].dropFirst(6).dropLast().trimmingCharacters(in: .whitespaces)
                game.clocks[game.line.count] = clk
            }
            t = t.replacingOccurrences(of: #"\[%[^\]]*\]"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            let ply = game.line.count
            game.comments[ply] = game.comments[ply].map { $0 + " " + t } ?? t
        }
        func flushToken() {
            defer { token = "" }
            guard !stopped, !token.isEmpty else { return }
            var t = Substring(token)
            while let f = t.first, f.isNumber { t = t.dropFirst() }
            while t.first == "." { t = t.dropFirst() }
            if t.isEmpty || ["1-0", "0-1", "1/2-1/2", "*", "½-½"].contains(String(token)) { return }
            if t.hasPrefix("$") { return }
            let san = String(t).trimmingCharacters(in: CharacterSet(charactersIn: "!?"))
            if san == "--" || san == "Z0" || !game.line.play(san: san) { stopped = true }
        }

        while i < chars.count {
            let ch = chars[i]
            switch ch {
            case "{":
                flushToken()
                var j = i + 1
                var text = ""
                while j < chars.count, chars[j] != "}" { text.append(chars[j]); j += 1 }
                if !stopped { addComment(text) }
                i = j
            case ";":
                flushToken()
                var j = i + 1
                var text = ""
                while j < chars.count, chars[j] != "\n" { text.append(chars[j]); j += 1 }
                if !stopped { addComment(text) }
                i = j
            case "(":
                flushToken()
                var depth = 1
                var j = i + 1
                while j < chars.count, depth > 0 {
                    if chars[j] == "{" {
                        while j < chars.count, chars[j] != "}" { j += 1 }
                    } else if chars[j] == "(" {
                        depth += 1
                    } else if chars[j] == ")" {
                        depth -= 1
                    }
                    j += 1
                }
                i = j - 1
            case " ", "\n", "\t", "\r", ")":
                flushToken()
            default:
                token.append(ch)
            }
            i += 1
        }
        return game
    }
}
