struct LoomSearch {
    private static let predicate: [Instr] = [
        .local(1), .push(.string("")), .binary(.eq), .shortCircuit(.or, 8),
        .local(0), .call(.lower, 1), .local(1), .call(.contains, 2)
    ]
    private static let filterLimit = 4
    private var filters: [Int: Filter] = [:]

    mutating func eval(_ index: Int, slots: [Value], locals: ValueBuffer, program: [Expr], work: inout Int) -> Value? {
        let code = program[index].code
        guard code.count == 2, case let .slot(slot) = code[0], case let .each(.filter, body, base) = code[1],
              slots.indices.contains(Int(slot)), case let .list(items) = slots[Int(slot)] else { return nil }
        let filter: Filter
        if let cached = filters[index] {
            filter = cached
        } else {
            guard program.indices.contains(Int(body)),
                  let compiled = Filter(program[Int(body)].code, item: Int32(base), program: program) else { return nil }
            if filters.count >= Self.filterLimit { filters.removeAll(keepingCapacity: true) }
            filters[index] = compiled
            filter = compiled
        }
        var steps = code.count
        guard case let .string(query) = filter.query.value(slots, locals, &steps),
              let hits = filter.run(items, query, &steps) else { return nil }
        work += steps
        return hits
    }

    private final class Filter {
        enum Kind {
            case helper
            case inline(lowercased: Bool)
        }

        private struct QueryEntry {
            let query: String
            let unique: Bool
            let rows: [Int]
            let hits: [Value]?
            let skippedRows: Int
            let skippedCells: Int
            let skippedCellCost: Int
            let exactSteps: Int
        }

        let kind: Kind
        let query: Operand
        let fields: [LoomFieldSite]

        init?(_ code: [Instr], item: Int32, program: [Expr]) {
            if let helper = Self.parseHelper(code, item: item, program: program) {
                self.kind = .helper
                self.query = helper.query
                self.fields = helper.fields
                return
            }
            if let inline = Self.parseInline(code, item: item) {
                self.kind = .inline(lowercased: inline.lowercased)
                self.query = inline.query
                self.fields = inline.fields
                return
            }
            return nil
        }

        private static func parseHelper(_ code: [Instr], item: Int32, program: [Expr]) -> (query: Operand, fields: [LoomFieldSite])? {
            guard code.count == 4 || code.count == 9,
                  case .local(item) = code[0], case let .field(first) = code[1],
                  let query = Operand(code[2]), query.isLoopInvariant(before: Int(item)),
                  case let .apply(fn, 2) = code[3], program.indices.contains(Int(fn)),
                  program[Int(fn)].code == LoomSearch.predicate else { return nil }
            if case .constant = query { return nil }
            if code.count == 4 {
                return (query, [first])
            }
            guard case .shortCircuit(.or, 9) = code[4], case .local(item) = code[5],
                  case let .field(second) = code[6], code[7] == code[2], code[8] == code[3] else { return nil }
            return (query, [first, second])
        }

        private static func parseInline(_ code: [Instr], item: Int32) -> (query: Operand, fields: [LoomFieldSite], lowercased: Bool)? {
            guard code.count == 8 || code.count == 9 else { return nil }
            let queryInstr: Instr
            if case .push(.string("")) = code[1], case .binary(.eq) = code[2] {
                queryInstr = code[0]
            } else if case .push(.string("")) = code[0], case .binary(.eq) = code[2] {
                queryInstr = code[1]
            } else {
                return nil
            }
            guard let query = Operand(queryInstr), query.isLoopInvariant(before: Int(item)) else { return nil }
            if case .constant = query { return nil }
            guard case let .shortCircuit(.or, target) = code[3], Int(target) == code.count,
                  case .local(item) = code[4], case let .field(field) = code[5] else { return nil }
            if code.count == 8 {
                guard code[6] == queryInstr, case .call(.contains, 2) = code[7] else { return nil }
                return (query, [field], false)
            }
            guard case .call(.lower, 1) = code[6], code[7] == queryInstr, case .call(.contains, 2) = code[8] else { return nil }
            return (query, [field], true)
        }

        private static let cellLimit = 8192
        private static let byteLimit = 1 << 20
        private static let cacheLimit = 16
        private static let cachedHitLimit = 4096
        private static let fieldCallSteps = 4 + 1
        private static let emptyQuerySteps = 4

        private var flatBytes: ContiguousArray<UInt8> = []
        private var cellStart: [Int] = []
        private var cellLen: [Int] = []
        private var cellCost: [Int] = []
        private var cellMask: [UInt64] = []
        private var cellLetters: [UInt32] = []
        private var cellPlain: [UInt8] = []
        private var cellGen: [UInt64] = []
        private var lastItems: [Value] = []
        private var generation: UInt64 = 0
        private var verifiedRecords = false
        private var allPopulated = false
        private var queryCache: [QueryEntry] = []
        private var cacheCursor = 0
        private var cachedHitCount = 0

        private func resetSource(_ items: [Value], count: Int) {
            flatBytes.removeAll(keepingCapacity: true)
            if cellGen.count != count {
                cellStart = Array(repeating: -1, count: count)
                cellLen = Array(repeating: 0, count: count)
                cellCost = Array(repeating: 0, count: count)
                cellMask = Array(repeating: 0, count: count)
                cellLetters = Array(repeating: 0, count: count)
                cellPlain = Array(repeating: 0, count: count)
                cellGen = Array(repeating: 0, count: count)
            }
            generation &+= 1
            if generation == 0 {
                generation = 1
                for i in cellGen.indices { cellGen[i] = 0 }
            }
            lastItems = items
            verifiedRecords = false
            allPopulated = false
            queryCache.removeAll(keepingCapacity: true)
            cacheCursor = 0
            cachedHitCount = 0
        }

        private func storeQueryCache(query: String, unique: Bool, rows: [Int], hits: [Value], skippedRows: Int, skippedCells: Int, skippedCellCost: Int, exactSteps: Int) {
            let storedHits: [Value]?
            if cachedHitCount + hits.count <= Self.cachedHitLimit {
                storedHits = hits
                cachedHitCount += hits.count
            } else {
                storedHits = nil
            }
            let entry = QueryEntry(query: query, unique: unique, rows: rows, hits: storedHits, skippedRows: skippedRows, skippedCells: skippedCells, skippedCellCost: skippedCellCost, exactSteps: exactSteps)
            if queryCache.count < Self.cacheLimit {
                queryCache.append(entry)
            } else {
                if let oldHits = queryCache[cacheCursor].hits { cachedHitCount -= oldHits.count }
                queryCache[cacheCursor] = entry
                cacheCursor = (cacheCursor + 1) % Self.cacheLimit
            }
        }

        private func lookupQueryCache(_ query: String, unique: Bool) -> (exact: QueryEntry?, prefix: QueryEntry?) {
            var bestPrefix: QueryEntry?
            var bestLen = 0
            let qCount = query.utf8.count
            for entry in queryCache {
                if LoomText.identical(entry.query, query) { return (entry, nil) }
                if unique, entry.unique, entry.query.utf8.count < qCount,
                   entry.query.utf8.count > bestLen,
                   query.utf8.starts(with: entry.query.utf8) {
                    bestPrefix = entry
                    bestLen = entry.query.utf8.count
                }
            }
            return (nil, bestPrefix)
        }

        private static func queryMasks(_ query: String) -> (bytes: UInt64, letters: UInt32, singleLetterBit: UInt32) {
            var bMask: UInt64 = 0
            var lMask: UInt32 = 0
            var count = 0
            var singleBit: UInt32 = 0
            for b in query.utf8 {
                count += 1
                bMask |= UInt64(1) &<< UInt64(b & 63)
                let d = b &- 97
                if d < 26 {
                    let bit = UInt32(1) &<< UInt32(d)
                    lMask |= bit
                    singleBit = bit
                }
            }
            return (bMask, lMask, count == 1 ? singleBit : 0)
        }

        private func populateCell(_ text: String, at index: Int, lowercased: Bool) -> (cost: Int, fallback: String?)? {
            let folded: String
            let cost: Int
            if lowercased {
                guard case let .string(lower) = LoomText.lower(.string(text)) else { return nil }
                folded = lower
                cost = (text.utf8.count >> 5) + (lower.utf8.count >> 5)
            } else {
                folded = text
                cost = text.utf8.count >> 5
            }
            let len = folded.utf8.count
            cellCost[index] = cost
            if flatBytes.count + len <= Self.byteLimit {
                let start = flatBytes.count
                var mask: UInt64 = 0
                var letters: UInt32 = 0
                var nonPlain: UInt8 = 0
                if #available(macOS 26, *) {
                    let sp = folded.utf8.span
                    flatBytes.reserveCapacity(start + len)
                    for i in sp.indices {
                        let b = sp[i]
                        flatBytes.append(b)
                        mask |= UInt64(1) &<< UInt64(b & 63)
                        let d = b &- 97
                        if d < 26 { letters |= UInt32(1) &<< UInt32(d) }
                        nonPlain |= b | (b == 13 ? 0x80 : 0)
                    }
                } else {
                    flatBytes.reserveCapacity(start + len)
                    for b in folded.utf8 {
                        flatBytes.append(b)
                        mask |= UInt64(1) &<< UInt64(b & 63)
                        let d = b &- 97
                        if d < 26 { letters |= UInt32(1) &<< UInt32(d) }
                        nonPlain |= b | (b == 13 ? 0x80 : 0)
                    }
                }
                cellStart[index] = start
                cellLen[index] = len
                cellMask[index] = mask
                cellLetters[index] = letters
                cellPlain[index] = nonPlain < 0x80 ? 1 : 0
                cellGen[index] = generation
                return (cost, nil)
            }
            cellStart[index] = -1
            cellLen[index] = 0
            cellMask[index] = UInt64.max
            cellLetters[index] = UInt32.max
            cellPlain[index] = 0
            cellGen[index] = 0
            return (cost, folded)
        }

        @available(macOS 26, *)
        private static func matchSpan(_ full: Span<UInt8>, start: Int, len: Int, plain: Bool, needle: Span<UInt8>) -> Int {
            let slice = full.extracting(start ..< start + len)
            guard let at = LoomText.find(slice, needle) else { return 0 }
            if plain { return 1 }
            if LoomText.isBoundary(slice, before: at),
               LoomText.isBoundary(slice, after: at + needle.count) { return 1 }
            return 2
        }

        private func matchesCell(_ index: Int, query: String, qMask: UInt64, qLetters: UInt32, singleLetterBit: UInt32, unique: Bool, fallback: String?) -> Bool {
            if let fallback {
                return LoomText.contains(fallback, query)
            }
            let start = cellStart[index]
            let len = cellLen[index]
            if unique {
                if (cellLetters[index] & qLetters) != qLetters { return false }
                if (cellMask[index] & qMask) != qMask { return false }
                if singleLetterBit != 0, cellPlain[index] != 0 { return true }
                if len < query.utf8.count { return false }
                if #available(macOS 26, *) {
                    let r = Self.matchSpan(flatBytes.span, start: start, len: len, plain: cellPlain[index] != 0, needle: query.utf8.span)
                    if r == 0 { return false }
                    if r == 1 { return true }
                } else {
                    let str = String(decoding: flatBytes[start ..< start + len], as: UTF8.self)
                    return LoomText.contains(str, query)
                }
            }
            let str = String(decoding: flatBytes[start ..< start + len], as: UTF8.self)
            return LoomText.contains(str, query)
        }

        @available(macOS 26, *)
        private static func scanPopulatedHelper(
            _ items: [Value], _ rows: [Int]?, fieldCount: Int, rowSteps: Int, callCost: Int,
            flat: Span<UInt8>, starts: [Int], lens: [Int], costs: [Int], masks: [UInt64], letters: [UInt32], plains: [UInt8],
            query: String, needle: Span<UInt8>, qMask: UInt64, qLetters: UInt32, singleLetterBit: UInt32,
            budget: Int, initialSkippedRows: Int, initialSkippedCells: Int, initialSkippedCost: Int, initialSpent: Int
        ) -> (rows: [Int], hits: [Value], skippedRows: Int, skippedCells: Int, skippedCellCost: Int, spent: Int)? {
            var spent = initialSpent
            var skippedRows = initialSkippedRows
            var skippedCells = initialSkippedCells
            var skippedCellCost = initialSkippedCost
            var matchedRows: [Int] = []
            var hits: [Value] = []
            let needleLen = needle.count
            let count = rows?.count ?? items.count
            var k = 0
            while k < count {
                let row = rows != nil ? rows![k] : k
                k += 1
                spent += rowSteps
                let base = row * fieldCount
                var matched = false
                var rowCellCost = 0
                var column = 0
                while column < fieldCount {
                    let idx = base + column
                    let cost = costs[idx]
                    spent += callCost + cost
                    rowCellCost += cost
                    guard spent <= budget else { return nil }
                    if (letters[idx] & qLetters) == qLetters, (masks[idx] & qMask) == qMask {
                        let plain = plains[idx] != 0
                        if singleLetterBit != 0, plain {
                            matchedRows.append(row)
                            hits.append(items[row])
                            matched = true
                            break
                        }
                        let len = lens[idx]
                        if len >= needleLen {
                            let start = starts[idx]
                            let r = matchSpan(flat, start: start, len: len, plain: plain, needle: needle)
                            if r == 1 {
                                matchedRows.append(row)
                                hits.append(items[row])
                                matched = true
                                break
                            }
                            if r == 2 {
                                var buf: [UInt8] = []
                                buf.reserveCapacity(len)
                                for p in start ..< start + len { buf.append(flat[p]) }
                                if LoomText.contains(String(decoding: buf, as: UTF8.self), query) {
                                    matchedRows.append(row)
                                    hits.append(items[row])
                                    matched = true
                                    break
                                }
                            }
                        }
                    }
                    column += 1
                }
                if !matched {
                    skippedRows += 1
                    skippedCells += fieldCount
                    skippedCellCost += rowCellCost
                }
            }
            return (matchedRows, hits, skippedRows, skippedCells, skippedCellCost, spent)
        }

        @available(macOS 26, *)
        private static func scanPopulatedInline(
            _ items: [Value], _ rows: [Int]?, rowBaseSteps: Int,
            flat: Span<UInt8>, starts: [Int], lens: [Int], costs: [Int], masks: [UInt64], letters: [UInt32], plains: [UInt8],
            query: String, needle: Span<UInt8>, qMask: UInt64, qLetters: UInt32, singleLetterBit: UInt32,
            budget: Int, initialSkippedRows: Int, initialSkippedCost: Int, initialSpent: Int
        ) -> (rows: [Int], hits: [Value], skippedRows: Int, skippedCellCost: Int, spent: Int)? {
            var spent = initialSpent
            var skippedRows = initialSkippedRows
            var skippedCellCost = initialSkippedCost
            var matchedRows: [Int] = []
            var hits: [Value] = []
            let needleLen = needle.count
            let count = rows?.count ?? items.count
            var k = 0
            while k < count {
                let row = rows != nil ? rows![k] : k
                k += 1
                let cost = costs[row]
                spent += rowBaseSteps + cost
                guard spent <= budget else { return nil }
                if (letters[row] & qLetters) == qLetters, (masks[row] & qMask) == qMask {
                    let plain = plains[row] != 0
                    if singleLetterBit != 0, plain {
                        matchedRows.append(row)
                        hits.append(items[row])
                        continue
                    }
                    let len = lens[row]
                    if len >= needleLen {
                        let start = starts[row]
                        let r = matchSpan(flat, start: start, len: len, plain: plain, needle: needle)
                        if r == 1 {
                            matchedRows.append(row)
                            hits.append(items[row])
                            continue
                        }
                        if r == 2 {
                            var buf: [UInt8] = []
                            buf.reserveCapacity(len)
                            for p in start ..< start + len { buf.append(flat[p]) }
                            if LoomText.contains(String(decoding: buf, as: UTF8.self), query) {
                                matchedRows.append(row)
                                hits.append(items[row])
                                continue
                            }
                        }
                    }
                }
                skippedRows += 1
                skippedCellCost += cost
            }
            return (matchedRows, hits, skippedRows, skippedCellCost, spent)
        }

        func run(_ items: [Value], _ query: String, _ steps: inout Int) -> Value? {
            guard items.count <= Self.cellLimit / fields.count else { return nil }
            switch kind {
            case .helper:
                return runHelper(items, query, &steps)
            case let .inline(lowercased):
                return runInline(items, query, lowercased: lowercased, &steps)
            }
        }

        private func runHelper(_ items: [Value], _ query: String, _ steps: inout Int) -> Value? {
            let fieldCount = fields.count
            let rowSteps = 1 + (fieldCount - 1)
            let count = items.count * fieldCount
            let sameSource = cellGen.count == count && generation != 0 && LazyEdit.sameListStorage(items, lastItems)
            if query.isEmpty {
                if !sameSource || !verifiedRecords {
                    for item in items {
                        guard case .record = item else { return nil }
                    }
                    if sameSource { verifiedRecords = true }
                }
                steps += items.count * (rowSteps + Self.fieldCallSteps + Self.emptyQuerySteps)
                return .list(items)
            }
            if !sameSource {
                resetSource(items, count: count)
            }
            let unique = LoomText.hasOneSpelling(query.utf8)
            let queryCost = query.utf8.count >> 5
            let callCost = Self.fieldCallSteps + LoomSearch.predicate.count + 2 * queryCost
            if sameSource {
                let (exact, prefix) = lookupQueryCache(query, unique: unique)
                if let exact {
                    let nextSteps = steps + exact.exactSteps
                    guard nextSteps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    steps = nextSteps
                    if let cachedHits = exact.hits { return .list(cachedHits) }
                    var hits: [Value] = []
                    hits.reserveCapacity(exact.rows.count)
                    for row in exact.rows { hits.append(items[row]) }
                    return .list(hits)
                }
                if let prefix {
                    let masks = Self.queryMasks(query)
                    let baseSteps = prefix.skippedRows * rowSteps + prefix.skippedCells * callCost + prefix.skippedCellCost
                    if #available(macOS 26, *), allPopulated {
                        guard steps + baseSteps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                        guard let res = Self.scanPopulatedHelper(
                            items, prefix.rows, fieldCount: fieldCount, rowSteps: rowSteps, callCost: callCost,
                            flat: flatBytes.span, starts: cellStart, lens: cellLen, costs: cellCost, masks: cellMask, letters: cellLetters, plains: cellPlain,
                            query: query, needle: query.utf8.span, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit,
                            budget: LoomRuntimeLimits.appExpressionSteps - steps,
                            initialSkippedRows: prefix.skippedRows, initialSkippedCells: prefix.skippedCells, initialSkippedCost: prefix.skippedCellCost, initialSpent: baseSteps
                        ) else { return nil }
                        steps += res.spent
                        storeQueryCache(query: query, unique: unique, rows: res.rows, hits: res.hits, skippedRows: res.skippedRows, skippedCells: res.skippedCells, skippedCellCost: res.skippedCellCost, exactSteps: res.spent)
                        return .list(res.hits)
                    }
                    var spent = baseSteps
                    guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    var skippedRows = prefix.skippedRows
                    var skippedCells = prefix.skippedCells
                    var skippedCellCost = prefix.skippedCellCost
                    var matchedRows: [Int] = []
                    var hits: [Value] = []
                    for row in prefix.rows {
                        let item = items[row]
                        spent += rowSteps
                        let base = row * fieldCount
                        var matched = false
                        var rowCellCost = 0
                        for column in 0..<fieldCount {
                            let idx = base + column
                            let cost: Int
                            var fallback: String?
                            if cellGen[idx] == generation {
                                cost = cellCost[idx]
                            } else {
                                guard case let .record(record) = item,
                                      case let .string(text) = fields[column].read(record),
                                      let resolved = populateCell(text, at: idx, lowercased: true) else {
                                    lastItems = []
                                    return nil
                                }
                                cost = resolved.cost
                                fallback = resolved.fallback
                            }
                            spent += callCost + cost
                            rowCellCost += cost
                            guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                            if matchesCell(idx, query: query, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit, unique: unique, fallback: fallback) {
                                matchedRows.append(row)
                                hits.append(item)
                                matched = true
                                break
                            }
                        }
                        if !matched {
                            skippedRows += 1
                            skippedCells += fieldCount
                            skippedCellCost += rowCellCost
                        }
                    }
                    steps += spent
                    storeQueryCache(query: query, unique: unique, rows: matchedRows, hits: hits, skippedRows: skippedRows, skippedCells: skippedCells, skippedCellCost: skippedCellCost, exactSteps: spent)
                    return .list(hits)
                }
                if #available(macOS 26, *), unique, allPopulated {
                    let masks = Self.queryMasks(query)
                    guard let res = Self.scanPopulatedHelper(
                        items, nil, fieldCount: fieldCount, rowSteps: rowSteps, callCost: callCost,
                        flat: flatBytes.span, starts: cellStart, lens: cellLen, costs: cellCost, masks: cellMask, letters: cellLetters, plains: cellPlain,
                        query: query, needle: query.utf8.span, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit,
                        budget: LoomRuntimeLimits.appExpressionSteps - steps,
                        initialSkippedRows: 0, initialSkippedCells: 0, initialSkippedCost: 0, initialSpent: 0
                    ) else { return nil }
                    steps += res.spent
                    storeQueryCache(query: query, unique: unique, rows: res.rows, hits: res.hits, skippedRows: res.skippedRows, skippedCells: res.skippedCells, skippedCellCost: res.skippedCellCost, exactSteps: res.spent)
                    return .list(res.hits)
                }
            }
            let masks = unique ? Self.queryMasks(query) : (bytes: UInt64(0), letters: UInt32(0), singleLetterBit: UInt32(0))
            var spent = 0
            var skippedRows = 0
            var skippedCells = 0
            var skippedCellCost = 0
            var matchedRows: [Int] = []
            var hits: [Value] = []
            var everyPopulated = true
            for row in items.indices {
                let item = items[row]
                spent += rowSteps
                let base = row * fieldCount
                var matched = false
                var rowCellCost = 0
                for column in 0..<fieldCount {
                    let idx = base + column
                    let cost: Int
                    var fallback: String?
                    if sameSource, cellGen[idx] == generation {
                        cost = cellCost[idx]
                    } else {
                        guard case let .record(record) = item,
                              case let .string(text) = fields[column].read(record),
                              let resolved = populateCell(text, at: idx, lowercased: true) else {
                            lastItems = []
                            return nil
                        }
                        cost = resolved.cost
                        fallback = resolved.fallback
                        if fallback != nil { everyPopulated = false }
                    }
                    spent += callCost + cost
                    rowCellCost += cost
                    guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    if matchesCell(idx, query: query, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit, unique: unique, fallback: fallback) {
                        matchedRows.append(row)
                        hits.append(item)
                        matched = true
                        if column + 1 < fieldCount { everyPopulated = false }
                        break
                    }
                }
                if !matched {
                    skippedRows += 1
                    skippedCells += fieldCount
                    skippedCellCost += rowCellCost
                }
            }
            if everyPopulated { allPopulated = true }
            steps += spent
            storeQueryCache(query: query, unique: unique, rows: matchedRows, hits: hits, skippedRows: skippedRows, skippedCells: skippedCells, skippedCellCost: skippedCellCost, exactSteps: spent)
            return .list(hits)
        }

        private func runInline(_ items: [Value], _ query: String, lowercased: Bool, _ steps: inout Int) -> Value? {
            if query.isEmpty {
                steps += items.count * (1 + Self.emptyQuerySteps)
                guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                return .list(items)
            }
            let count = items.count
            let sameSource = cellGen.count == count && generation != 0 && LazyEdit.sameListStorage(items, lastItems)
            if !sameSource {
                resetSource(items, count: count)
            }
            let unique = LoomText.hasOneSpelling(query.utf8)
            let queryCost = query.utf8.count >> 5
            let bodySteps = lowercased ? 9 : 8
            let rowBaseSteps = 1 + bodySteps + 2 * queryCost
            if sameSource {
                let (exact, prefix) = lookupQueryCache(query, unique: unique)
                if let exact {
                    let nextSteps = steps + exact.exactSteps
                    guard nextSteps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    steps = nextSteps
                    if let cachedHits = exact.hits { return .list(cachedHits) }
                    var hits: [Value] = []
                    hits.reserveCapacity(exact.rows.count)
                    for row in exact.rows { hits.append(items[row]) }
                    return .list(hits)
                }
                if let prefix {
                    let masks = Self.queryMasks(query)
                    let baseSteps = prefix.skippedRows * rowBaseSteps + prefix.skippedCellCost
                    if #available(macOS 26, *), allPopulated {
                        guard steps + baseSteps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                        guard let res = Self.scanPopulatedInline(
                            items, prefix.rows, rowBaseSteps: rowBaseSteps,
                            flat: flatBytes.span, starts: cellStart, lens: cellLen, costs: cellCost, masks: cellMask, letters: cellLetters, plains: cellPlain,
                            query: query, needle: query.utf8.span, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit,
                            budget: LoomRuntimeLimits.appExpressionSteps - steps,
                            initialSkippedRows: prefix.skippedRows, initialSkippedCost: prefix.skippedCellCost, initialSpent: baseSteps
                        ) else { return nil }
                        steps += res.spent
                        storeQueryCache(query: query, unique: unique, rows: res.rows, hits: res.hits, skippedRows: res.skippedRows, skippedCells: res.skippedRows, skippedCellCost: res.skippedCellCost, exactSteps: res.spent)
                        return .list(res.hits)
                    }
                    var spent = baseSteps
                    guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    var skippedRows = prefix.skippedRows
                    var skippedCellCost = prefix.skippedCellCost
                    var matchedRows: [Int] = []
                    var hits: [Value] = []
                    let field = fields[0]
                    for row in prefix.rows {
                        let item = items[row]
                        let cost: Int
                        var fallback: String?
                        if cellGen[row] == generation {
                            cost = cellCost[row]
                        } else {
                            guard case let .record(record) = item,
                                  case let .string(raw) = field.read(record),
                                  let resolved = populateCell(raw, at: row, lowercased: lowercased) else {
                                lastItems = []
                                return nil
                            }
                            cost = resolved.cost
                            fallback = resolved.fallback
                        }
                        spent += rowBaseSteps + cost
                        guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                        if matchesCell(row, query: query, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit, unique: unique, fallback: fallback) {
                            matchedRows.append(row)
                            hits.append(item)
                        } else {
                            skippedRows += 1
                            skippedCellCost += cost
                        }
                    }
                    steps += spent
                    storeQueryCache(query: query, unique: unique, rows: matchedRows, hits: hits, skippedRows: skippedRows, skippedCells: skippedRows, skippedCellCost: skippedCellCost, exactSteps: spent)
                    return .list(hits)
                }
                if #available(macOS 26, *), unique, allPopulated {
                    let masks = Self.queryMasks(query)
                    guard let res = Self.scanPopulatedInline(
                        items, nil, rowBaseSteps: rowBaseSteps,
                        flat: flatBytes.span, starts: cellStart, lens: cellLen, costs: cellCost, masks: cellMask, letters: cellLetters, plains: cellPlain,
                        query: query, needle: query.utf8.span, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit,
                        budget: LoomRuntimeLimits.appExpressionSteps - steps,
                        initialSkippedRows: 0, initialSkippedCost: 0, initialSpent: 0
                    ) else { return nil }
                    steps += res.spent
                    storeQueryCache(query: query, unique: unique, rows: res.rows, hits: res.hits, skippedRows: res.skippedRows, skippedCells: res.skippedRows, skippedCellCost: res.skippedCellCost, exactSteps: res.spent)
                    return .list(res.hits)
                }
            }
            let masks = unique ? Self.queryMasks(query) : (bytes: UInt64(0), letters: UInt32(0), singleLetterBit: UInt32(0))
            let field = fields[0]
            var spent = 0
            var skippedRows = 0
            var skippedCellCost = 0
            var matchedRows: [Int] = []
            var hits: [Value] = []
            var everyPopulated = true
            for row in items.indices {
                let item = items[row]
                let cost: Int
                var fallback: String?
                if sameSource, cellGen[row] == generation {
                    cost = cellCost[row]
                } else {
                    guard case let .record(record) = item,
                          case let .string(raw) = field.read(record),
                          let resolved = populateCell(raw, at: row, lowercased: lowercased) else {
                        lastItems = []
                        return nil
                    }
                    cost = resolved.cost
                    fallback = resolved.fallback
                    if fallback != nil { everyPopulated = false }
                }
                spent += rowBaseSteps + cost
                guard steps + spent <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                if matchesCell(row, query: query, qMask: masks.bytes, qLetters: masks.letters, singleLetterBit: masks.singleLetterBit, unique: unique, fallback: fallback) {
                    matchedRows.append(row)
                    hits.append(item)
                } else {
                    skippedRows += 1
                    skippedCellCost += cost
                }
            }
            if everyPopulated { allPopulated = true }
            steps += spent
            storeQueryCache(query: query, unique: unique, rows: matchedRows, hits: hits, skippedRows: skippedRows, skippedCells: skippedRows, skippedCellCost: skippedCellCost, exactSteps: spent)
            return .list(hits)
        }
    }
}
