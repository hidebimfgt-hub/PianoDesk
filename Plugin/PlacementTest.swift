import AppKit

@main
struct PlacementTest {
    static func main() throws {
        var roll = Roll(words: [Int32](repeating: 0, count: Roll.size))
        // Bars 33-36, 960 PPQ, 120 BPM, 4/4.
        roll.words.replaceSubrange(0..<7, with: [33, 36, 3840, 120_000, 4, 4, 6])
        // Bar 33 and bar 36 are rests; pitch 48 is re-struck at tick 4800.
        let notes: [(tick: Int, key: Int, velocity: Int)] = [
            (3840, 48, 70), (4800, 48, 0), (4800, 48, 90),
            (5760, 48, 0), (7680, 55, 64), (11520, 55, 0)
        ]
        for (i, note) in notes.enumerated() {
            roll.words[8 + 2 * i] = Int32(note.tick)
            roll.words[9 + 2 * i] = Int32((note.key << 8) | note.velocity)
        }

        let expected: [[Int]] = [
            [3840, 144, 48, 70], [4800, 128, 48, 0], [4800, 144, 48, 90],
            [5760, 128, 48, 0], [7680, 144, 55, 64], [11520, 128, 55, 0]
        ]
        let placedAtNine = try Song(roll.midi(forPlacement:true,destination:9))
        precondition(placedAtNine.tracks[0].title=="PianoDesk 9-12")
        let request=Transfer(first:9,bars:4,midi:try roll.midi(forPlacement:true,destination:9))
        let ticket=Transfer.Ticket(token:UUID(),created:Date())
        let inbox=Transfer.board(ticket.token.uuidString)
        let original=NSPasteboard.general.changeCount
        inbox.clearContents()
        defer{inbox.releaseGlobally()}
        let bytes=try JSONEncoder().encode(request)
        precondition(inbox.setData(bytes,forType:Transfer.input))
        let decoded=try JSONDecoder().decode(Transfer.self,from:inbox.data(forType:Transfer.input)!)
        precondition(decoded.label==placedAtNine.tracks[0].title && decoded.midi==request.midi)
        precondition(NSPasteboard.general.changeCount==original)
        let tempo = Data([255, 81, 3])
        let meter = Data([255, 88, 4])
        // One empty bar (3840 ticks) before End of Track.
        let trailingRest: [UInt8] = [0x9E, 0x00, 255, 47, 0]

        let normal = try roll.midi()
        let explicitNormal = try roll.midi(forPlacement: false)
        let placement = try roll.midi(forPlacement: true)

        precondition(normal == explicitNormal, "Default must be forPlacement: false")
        precondition(normal.range(of: tempo) != nil, "Default must contain tempo")
        precondition(normal.range(of: meter) != nil, "Default must contain meter")
        precondition(placement.range(of: tempo) == nil, "Placement must omit tempo")
        precondition(placement.range(of: meter) == nil, "Placement must omit meter")

        for data in [normal, placement] {
            let track = try Song(data).tracks[0]
            let actual = track.events.filter { $0.on || $0.off }.map {
                [$0.t] + $0.bytes.prefix(3).map { Int($0) }
            }
            precondition(actual == expected, "Timing, pitches or velocities changed: \(actual)")
            precondition(!track.faulty, "Track must not be faulty")
            precondition(data.suffix(trailingRest.count).elementsEqual(trailingRest), "Trailing rest changed")
        }

        let empty = Roll(words: [Int32](repeating: 0, count: Roll.size))
        for forPlacement in [false, true] {
            var threw = false
            do { _ = try empty.midi(forPlacement: forPlacement) } catch { threw = true }
            precondition(threw, "Empty Roll must throw")
        }
        print("PlacementTest passed")
    }
}
