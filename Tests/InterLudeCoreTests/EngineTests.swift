//  EngineTests.swift
//  InterLudeCoreTests
//
//  The detector's rules, both playouts, jingle matching and learning, and finding the newsreader in transcripts.

import Testing
import Foundation
@testable import InterLudeCore

/// Synthetic timelines: 3 s windows every 1.5 s.
func samples(from start: Double, speech: Bool, seconds: Double, bed: Double = 0.1) -> [ScoreSample] {
    stride(from: start, to: start + seconds, by: 1.5).map {
        ScoreSample(time: $0, speech: speech ? 0.9 : 0.05, music: speech ? bed : 0.9)
    }
}
// 2026-10-12 05:30:00 UTC is a multiple of 3600*... use a base on the hour
let hour: Double = 1_791_781_200 - (1_791_781_200.truncatingRemainder(dividingBy: 3600))

@Test func opensAfterSustainedSpeechNearSlot() {
    var d = NewsDetector()
    for s in samples(from: hour + 30 * 60 - 60, speech: false, seconds: 60) { d.ingest(s) }
    for s in samples(from: hour + 30 * 60 + 5, speech: true, seconds: 15) { d.ingest(s) }
    #expect(d.openBlock == nil)                       // 15 s is not enough
    for s in samples(from: hour + 30 * 60 + 20, speech: true, seconds: 20) { d.ingest(s) }
    #expect(d.openBlock != nil)
    #expect(abs(d.openBlock!.start - (hour + 30 * 60 + 5)) < 0.01)
}

@Test func closesWhenMusicReturnsAndWidensToSegments() {
    var d = NewsDetector()
    for s in samples(from: hour + 30 * 60, speech: true, seconds: 150) { d.ingest(s) }
    for s in samples(from: hour + 30 * 60 + 150, speech: false, seconds: 30) { d.ingest(s) }
    let b = try! #require(d.blocks.first)
    #expect(b.end != nil && !b.doubtful)
    #expect(d.isNews(segmentStart: hour + 30 * 60 + 100))
    #expect(!d.isNews(segmentStart: hour + 30 * 60 + 200))
}

@Test func ignoresSpeechOutsideSlot() {
    var d = NewsDetector()
    for s in samples(from: hour + 15 * 60, speech: true, seconds: 120) { d.ingest(s) }
    #expect(d.blocks.isEmpty)
}

@Test func gapsUpTo8SecondsStayInBlock() {
    var d = NewsDetector()
    for s in samples(from: hour + 1800, speech: true, seconds: 30) { d.ingest(s) }
    for s in samples(from: hour + 1830, speech: false, seconds: 4) { d.ingest(s) }
    for s in samples(from: hour + 1834, speech: true, seconds: 30) { d.ingest(s) }
    #expect(d.openBlock != nil)
}

@Test func longestMuteClosesBlock() {
    var d = NewsDetector()
    for s in samples(from: hour + 1800, speech: true, seconds: 600) { d.ingest(s) }
    let b = try! #require(d.blocks.first)
    #expect(b.timedOut && b.end != nil)
}

@Test func notNewsHoldsWhileTalkContinues() {
    var cfg = DetectorConfig(); cfg.slotBeforeMinutes = 5
    var d = NewsDetector(config: cfg)
    for s in samples(from: hour + 1800 - 120, speech: true, seconds: 100) { d.ingest(s) }   // already analysed, ahead of the listener
    #expect(d.openBlock != nil)
    d.rejectOpenBlock(at: hour + 1800 - 60)          // the listener has only reached -60 s
    #expect(d.blocks[0].falseStart)
    #expect(d.openBlock == nil)                      // the same talk carrying on is not muted again
    for s in samples(from: hour + 1800 - 20, speech: true, seconds: 40) { d.ingest(s) }
    #expect(d.openBlock == nil)
}

@Test func notNewsStillCatchesABulletinAfterABreak() {
    var cfg = DetectorConfig(); cfg.slotBeforeMinutes = 5
    var d = NewsDetector(config: cfg)
    for s in samples(from: hour + 1800 - 120, speech: true, seconds: 60) { d.ingest(s) }    // presenter chat
    d.rejectOpenBlock(at: hour + 1800 - 90)
    for s in samples(from: hour + 1800 - 60, speech: false, seconds: 6) { d.ingest(s) }     // jingle
    for s in samples(from: hour + 1800 - 54, speech: true, seconds: 60) { d.ingest(s) }     // the news
    #expect(d.openBlock != nil && d.openBlock!.start >= hour + 1800 - 54)
    #expect(d.isNews(segmentStart: hour + 1800 - 20))
}

@Test func notNewsStaysUnmutedWhenSpeechStops() {
    var cfg = DetectorConfig(); cfg.slotBeforeMinutes = 5
    var d = NewsDetector(config: cfg)
    for s in samples(from: hour + 1800 - 120, speech: true, seconds: 30) { d.ingest(s) }
    for s in samples(from: hour + 1800 - 90, speech: false, seconds: 60) { d.ingest(s) }
    d.rejectOpenBlock(at: hour + 1800 - 100)
    #expect(d.openBlock == nil)
    for s in samples(from: hour + 1800 - 30, speech: true, seconds: 15) { d.ingest(s) }
    #expect(d.openBlock == nil)
}

@Test func playoutRefreshPendingRemutes() {
    var p = Playout(liveEdge: 100, delaySeconds: 60)
    for _ in 0..<8 { _ = p.tick(muteNews: true) { _ in false } }
    p.refreshPending(from: 94) { $0 >= 95 }
    let m = Dictionary(uniqueKeysWithValues: p.window.map { ($0.index, $0.source) })
    #expect(m[93] == .station && m[94] == .station && m[95] == .silence && m[96] == .silence)
}

@Test func playoutKeepsConstantDelayAndWindow() {
    var p = Playout(liveEdge: 1000, delaySeconds: 60)
    #expect(p.next == 989)
    var out: [ListedSegment] = []
    for _ in 0..<20 { out.append(p.tick(muteNews: true) { _ in false }) }
    #expect(out.map(\.index) == Array(989..<1009))
    #expect(p.window.count == 6 && p.mediaSequence == 14)
}

@Test func playoutMutesNewsSegmentsThenReturns() {
    var p = Playout(liveEdge: 100, delaySeconds: 60)
    var srcs: [SegmentSource] = []
    for _ in 0..<10 { srcs.append(p.tick(muteNews: true) { (94...96).contains($0) }.source) }
    #expect(srcs.filter { $0 == .silence }.count == 3)
    #expect(srcs[5] == .silence && srcs[7] == .silence && srcs[8] == .station)
}

@Test func playoutStartsMutedInsideOpenBlock() {
    var p = Playout(liveEdge: 100, delaySeconds: 60)
    #expect(p.tick(muteNews: true) { _ in true }.source == .silence)
}

@Test func playoutLongestMuteLimit() {
    var p = Playout(liveEdge: 100, delaySeconds: 60, maxMuteSeconds: 32)
    let s = (0..<10).map { _ in p.tick(muteNews: true) { _ in true }.source }
    #expect(s.prefix(5).allSatisfy { $0 == .silence } && s[5] == .station)
    #expect(!p.log.isEmpty)
}

@Test func muteSwitchOffNeverMutes() {
    var p = Playout(liveEdge: 100, delaySeconds: 60)
    #expect(p.tick(muteNews: false) { _ in true }.source == .station)
}

@Test func identMatcherFindsEmbeddedClip() {
    // A tone sweep embedded in noise should be found at the right offset.
    func sweep(_ n: Int) -> [Float] { (0..<n).map { i in sin(Float(i) * (0.02 + 0.00002 * Float(i)).truncatingRemainder(dividingBy: 1.5)) } }
    var rng = SystemRandomNumberGenerator()
    func noise(_ n: Int) -> [Float] { (0..<n).map { _ in Float.random(in: -0.3...0.3, using: &rng) } }
    let clip = sweep(48000 * 3)
    let stream = noise(48000 * 4) + clip + noise(48000 * 4)
    let ref = IdentFeatures.extract(clip)
    let feats = IdentFeatures.extract(stream)
    let m = IdentMatcher.bestMatch(reference: ref, in: feats)
    #expect(m != nil && m!.score > 0.8)
    let expected = 48000 * 4 / IdentFeatures.hop
    #expect(abs(m!.offset - expected) <= 2)
}

@Test func castMessageRoundTrips() throws {
    let framed = CastWire.encode(source: "sender-0", destination: "receiver-0", namespace: "urn:x-cast:com.google.cast.tp.connection", payload: "{\"type\":\"CONNECT\"}")
    let len = Int(framed[0]) << 24 | Int(framed[1]) << 16 | Int(framed[2]) << 8 | Int(framed[3])
    #expect(len == framed.count - 4)
    let m = try #require(CastWire.decode(Array(framed.dropFirst(4))))
    #expect(m.source == "sender-0" && m.destination == "receiver-0" && m.payload == "{\"type\":\"CONNECT\"}")
    #expect(m.namespace.hasSuffix("tp.connection"))
    // Known wire bytes: version=0, then source string field 2.
    #expect(Array(framed[4..<8]) == [0x08, 0x00, 0x12, 0x08])
}

@Test func castRejectsImpossibleLengths() {
    // A string field whose varint length is 2^63 or more, which once trapped converting to Int.
    #expect(CastWire.decode([0x12] + Array(repeating: 0xFF, count: 9) + [0x01]) == nil)
    // A length that fits Int but runs past the end of the message.
    #expect(CastWire.decode([0x12, 0x05, 0x61]) == nil)
}

@Test func castOversizedFrameEmptiesTheBuffer() {
    let good = CastWire.encode(source: "a", destination: "b", namespace: "n", payload: "1")
    var buffer = Array(good) + [0xFF, 0xFF, 0xFF, 0xFF, 0x00]            // then a header announcing 4 GB
    #expect(CastWire.takeMessages(from: &buffer) == nil)
    #expect(buffer.isEmpty)
    // A frame of exactly the limit is still waited for.
    let limit = CastWire.maxFrame
    buffer = [UInt8(limit >> 24), UInt8((limit >> 16) & 0xFF), UInt8((limit >> 8) & 0xFF), UInt8(limit & 0xFF)]
    #expect(CastWire.takeMessages(from: &buffer)?.isEmpty == true)
    #expect(buffer.count == 4)
}

@Test func castFramesSplitAcrossReads() throws {
    let one = CastWire.encode(source: "a", destination: "b", namespace: "n", payload: "1")
    let two = CastWire.encode(source: "a", destination: "b", namespace: "n", payload: "2")
    var buffer = Array(one) + Array(two.prefix(5))
    #expect(CastWire.takeMessages(from: &buffer)?.map(\.payload) == ["1"])
    #expect(buffer.count == 5)                                          // the partial frame waits for the rest
    buffer += Array(two.dropFirst(5))
    #expect(CastWire.takeMessages(from: &buffer)?.map(\.payload) == ["2"])
    #expect(buffer.isEmpty)
}

@Test func castReceiverStatusIsRead() {
    let status: [String: Any] = ["status": ["applications": [["appId": CastWire.defaultReceiverAppId, "transportId": "t-1", "sessionId": "s-1"]]]]
    #expect(CastWire.defaultReceiver(in: status)?.transportId == "t-1")
    #expect(CastWire.stillOurs(status, sessionId: "s-1"))
    #expect(!CastWire.stillOurs(status, sessionId: "s-2"))
    #expect(CastWire.defaultReceiver(in: ["status": ["applications": []]]) == nil)
}

@Test func identOnlyIgnoresSpeechButMutesOnIdent() {
    var cfg = DetectorConfig(); cfg.identOnly = true
    var d = NewsDetector(config: cfg)
    for s in samples(from: hour + 1800, speech: true, seconds: 60) { d.ingest(s) }
    #expect(d.blocks.isEmpty)
    d.identMatch(at: hour + 1860, score: 0.9)
    #expect(d.openBlock != nil)
    for s in samples(from: hour + 1860, speech: true, seconds: 100) { d.ingest(s) }
    for s in samples(from: hour + 1960, speech: false, seconds: 30) { d.ingest(s) }
    #expect(d.openBlock == nil && d.blocks.count == 1)
}

@Test func slotWindowIsNarrowAndAsymmetric() {
    let d = NewsDetector()
    #expect(d.inSlot(hour + 1800 + 30))        // 30 s after
    #expect(d.inSlot(hour + 1800 - 50))        // 50 s before
    #expect(d.inSlot(hour + 3600 + 150))       // 2.5 min after the hour
    #expect(!d.inSlot(hour + 1800 - 240))      // 4 min before: a presenter over a song
    #expect(!d.inSlot(hour + 1800 + 240))
}

@Test func oldProfilesStillDecode() throws {
    let old = #"{"speechThreshold":0.7,"slotWindowMinutes":4,"slotMinutes":[0,30]}"#
    let c = try JSONDecoder().decode(DetectorConfig.self, from: Data(old.utf8))
    #expect(c.speechThreshold == 0.7 && c.slotAfterMinutes == 3 && c.maxMuteSeconds == 480)
}

@Test func newsHeardUsesSpeechTheListenerHasReached() {
    var d = NewsDetector()
    for s in samples(from: hour + 1800, speech: true, seconds: 120) { d.ingest(s) }          // the bulletin
    for s in samples(from: hour + 1920, speech: false, seconds: 60) { d.ingest(s) }
    for s in samples(from: hour + 1980, speech: true, seconds: 15) { d.ingest(s) }           // later chat, already analysed
    let b = d.markNewsHeard(listenerTime: hour + 1850)
    #expect(b != nil && abs(b!.start - (hour + 1800)) < 0.01)
    let later = d.markNewsHeard(listenerTime: hour + 2000)     // prefers the long run over the short one
    #expect(later != nil && abs(later!.start - (hour + 1800)) < 0.01)
}

@Test func promotionFindsAShortSharedStretchAtDifferentOffsets() {
    var rng = SystemRandomNumberGenerator()
    func noise(_ n: Int) -> [Float] { (0..<n).map { _ in Float.random(in: -0.4...0.4, using: &rng) } }
    func sweep(_ n: Int) -> [Float] { (0..<n).map { i in sin(Float(i) * (0.01 + 0.00003 * Float(i % 48000))) } }
    let jingle = sweep(48000 * 3)
    // Three windows with the jingle at different places, one without.
    let windows = [noise(48000 * 5) + jingle + noise(48000 * 20), noise(48000 * 12) + jingle + noise(48000 * 13),
                   noise(48000 * 20) + jingle + noise(48000 * 5), noise(48000 * 28)]
    let cands = windows.map { IdentFeatures.extract($0) }
    let ref = IdentMatcher.promote(candidates: cands)
    #expect(ref != nil)
    #expect(IdentMatcher.promote(candidates: [cands[3], cands[3].reversed(), Array(cands[0].prefix(100))]) == nil)
}

@Test func identMatchOutsideSlotIsIgnored() {
    var d = NewsDetector()
    d.identMatch(at: hour + 15 * 60, score: 0.95)
    #expect(d.openBlock == nil)
    d.identMatch(at: hour + 30 * 60 + 20, score: 0.95)
    #expect(d.openBlock != nil)
}

@Test func newsThemeMovesTheStartPastThePresenter() {
    var d = NewsDetector()
    // Presenter starts talking at :30:10, runs into the bulletin; the theme starts at :30:40.
    for s in samples(from: hour + 1810, speech: true, seconds: 40) { d.ingest(s) }
    #expect(d.openBlock?.start == hour + 1810)
    d.identMatch(at: hour + 1840, score: 0.95)
    #expect(d.openBlock?.start == hour + 1840 && d.openBlock?.anchoredOnIdent == true)
    #expect(!d.isNews(segmentStart: hour + 1815))       // the handover plays
    d.identMatch(at: hour + 1850, score: 0.95)          // heard again in the next chunk: no change
    #expect(d.openBlock?.start == hour + 1840)
}

@Test func findsNewsOpeningAndSignOffInTranscripts() {
    // From the 17:30 BST bulletin on 12 October (on-device transcript).
    let start = [SpokenPhrase(start: 7.0, end: 11.2, text: "It's called Goodwife from Friedberg, and we'll be back with Republican, Matilda Finn,"),
                 SpokenPhrase(start: 12.1, end: 13.3, text: "Slim after this news."),
                 SpokenPhrase(start: 14.0, end: 14.8, text: " Six music."),
                 SpokenPhrase(start: 15.6, end: 16.5, text: " This is BBC "),
                 SpokenPhrase(start: 16.5, end: 17.7, text: "Radio, 6 "),
                 SpokenPhrase(start: 18.5, end: 19.6, text: " BBC News at "),
                 SpokenPhrase(start: 19.6, end: 20.5, text: "5.30")]
    #expect(NewsPhrases.opening(in: start) == 16.5)      // "… BBC News at"; the station ident before it isn't news
    let end = [SpokenPhrase(start: 32.5, end: 37.0, text: "said the waterway is now on the road to recovery."),
               SpokenPhrase(start: 37.2, end: 37.8, text: " Now, 6 "),
               SpokenPhrase(start: 37.8, end: 38.5, text: "music news."),
               SpokenPhrase(start: 38.5, end: 38.9, text: " Your next "),
               SpokenPhrase(start: 38.9, end: 39.6, text: "update's at "),
               SpokenPhrase(start: 39.6, end: 40.2, text: "6.30."),
               SpokenPhrase(start: 41.0, end: 43.1, text: " Get 6 music on your smart speaker.")]
    #expect(NewsPhrases.signOff(in: end) == 40.2)
    #expect(NewsPhrases.signOff(in: start, after: 14) == nil)      // the presenter's "after this news" comes before
    let lastOfTheEvening = [SpokenPhrase(start: 184.6, end: 187.1, text: "overnight lows of between 12 and 15 Celsius."),
                            SpokenPhrase(start: 187.1, end: 187.6, text: " That's "), SpokenPhrase(start: 187.6, end: 187.9, text: "6 music "),
                            SpokenPhrase(start: 187.9, end: 188.3, text: "news for "), SpokenPhrase(start: 188.3, end: 188.9, text: "tonight."),
                            SpokenPhrase(start: 192.4, end: 193.2, text: " This is 6 Music.")]
    #expect(NewsPhrases.signOff(in: lastOfTheEvening, after: 45, names: ["6 music news", "six music news"]) == 188.3)
    #expect(NewsPhrases.signOff(in: lastOfTheEvening, after: 45) == nil)        // another station's name doesn't count
}

@Test func stationNewsNamesOpenAndCloseUnlessTrailed() {
    let names = ["newsbeat"]
    let trail = [SpokenPhrase(start: 2, end: 5, text: "Stay with us, Newsbeat is coming up"),
                 SpokenPhrase(start: 6, end: 9, text: "but first, after Newsbeat, the new single.")]
    #expect(NewsPhrases.opening(in: trail, names: names) == nil)
    let opening = [SpokenPhrase(start: 2, end: 4, text: "Right, it's 12.30."),
                   SpokenPhrase(start: 4.5, end: 6, text: "Newsbeat. I'm Sam,"), SpokenPhrase(start: 6, end: 9, text: "here are the headlines.")]
    #expect(NewsPhrases.opening(in: opening, names: names) == 2)
    #expect(NewsPhrases.opening(in: opening) == nil)
    let end = [SpokenPhrase(start: 120, end: 123, text: "and that's Newsbeat."), SpokenPhrase(start: 123.2, end: 124, text: "More at 5.")]
    #expect(NewsPhrases.signOff(in: end, after: 60, names: names) == 123)
}

@Test func handoverToTheNewsIgnoresTrails() {
    func heard(_ text: String) -> Double? { NewsPhrases.handover(in: [SpokenPhrase(start: 1, end: 4, text: text)]) }
    #expect(heard("Now here's the news with Jo Smith.") == 1)
    #expect(heard("It's time for the news.") == 1)
    #expect(heard("BBC News at half past.") == 1)
    #expect(heard("We'll have more after the news.") == nil)
    #expect(heard("Slim after this news.") == nil)
    #expect(heard("The news is next, but first…") == nil)
    #expect(heard("News in a minute.") == nil)
    #expect(heard("Some good news from Glastonbury.") == nil)
    #expect(heard("Newsome's new record.") == nil)
    #expect(NewsPhrases.handover(in: [SpokenPhrase(start: 1, end: 3, text: "Coming up after the"),
                                      SpokenPhrase(start: 3, end: 4, text: "news, the chart.")]) == nil)
}

@Test func handoverOpensOnceSpeechCarriesOn() {
    var d = NewsDetector()
    // The presenter talks from :28:30, before the slot window, straight into the news.
    for s in samples(from: hour + 1710, speech: true, seconds: 80) { d.ingest(s) }
    #expect(d.openBlock == nil)
    d.newsHandover(at: hour + 1785)
    #expect(d.openBlock == nil)                                     // not yet 10 s of speech after it
    for s in samples(from: hour + 1790, speech: true, seconds: 10) { d.ingest(s) }
    #expect(d.openBlock?.start == hour + 1785 && d.openBlock?.anchoredOnIdent == false)
}

@Test func handoverWithoutSpeechOrAwayFromSlotDoesNothing() {
    var d = NewsDetector()
    d.newsHandover(at: hour + 1795)
    for s in samples(from: hour + 1795, speech: false, seconds: 90) { d.ingest(s) }   // a song follows
    #expect(d.blocks.isEmpty)
    var e = NewsDetector()
    for s in samples(from: hour + 900, speech: true, seconds: 15) { e.ingest(s) }
    e.newsHandover(at: hour + 905)                                  // quarter past: no bulletin due
    for s in samples(from: hour + 915, speech: true, seconds: 15) { e.ingest(s) }
    #expect(e.blocks.isEmpty)
}

@Test func signOffSearchStartFollowsLearnedLengths() {
    var profile = StationProfile()
    #expect(profile.signOffSearchStart == 45)
    for length in [150.0, 160, 170, 180, 190] { profile.learn(start: hour + 1830, end: hour + 1830 + length) }
    #expect(profile.signOffSearchStart == 90)
}

@Test func signOffEndsTheBlockAndPausesReopening() {
    var d = NewsDetector()
    for s in samples(from: hour + 1810, speech: true, seconds: 200) { d.ingest(s) }     // bulletin, then presenter talk
    d.endBlock(at: hour + 1980, why: "newsreader signed off")
    #expect(d.blocks.count == 1 && d.blocks[0].end == hour + 1980)
    for s in samples(from: hour + 2010, speech: true, seconds: 60) { d.ingest(s) }     // trail and chat
    #expect(d.openBlock == nil)
    #expect(!d.isNews(segmentStart: hour + 1990))
}

@Test func signOffMovesAnEndThatMusicAlreadyClosed() {
    var d = NewsDetector()
    for s in samples(from: hour + 1810, speech: true, seconds: 200) { d.ingest(s) }
    for s in samples(from: hour + 2010, speech: false, seconds: 20) { d.ingest(s) }
    #expect(d.blocks[0].end != nil && d.blocks[0].end! > hour + 2000)
    d.endBlock(at: hour + 1980, why: "newsreader signed off")
    #expect(d.blocks[0].end == hour + 1980)
}

@Test func releasedTalkStaysUnmutedButTheThemeStillOpensABlock() {
    var d = NewsDetector()
    for s in samples(from: hour + 60, speech: true, seconds: 50) { d.ingest(s) }          // chat at 1 minute past
    let id = d.openBlock!.id
    d.rejectOpenBlock(at: hour + 60, why: "no news theme or newsreader heard: presenter talk")
    #expect(!d.isNews(segmentStart: hour + 70))
    for s in samples(from: hour + 110, speech: true, seconds: 20) { d.ingest(s) }         // the chat goes on
    #expect(d.openBlock == nil)
    d.identMatch(at: hour + 130, score: 0.9)                                             // a late theme after all
    #expect(d.openBlock != nil && d.openBlock!.id != id)
}

@Test func bulletinMinutesAreLearnedFromStarts() {
    var profile = StationProfile()
    // Eleven bulletins on the hour, some anchored a few seconds before it: not enough yet.
    for i in 0..<11 { profile.learn(start: hour + Double(i) * 3600 + (i % 2 == 0 ? 35 : -5), end: hour + Double(i) * 3600 + 200) }
    #expect(profile.detector.slotMinutes == [0, 30])
    profile.learn(start: hour + 11 * 3600 + 40, end: hour + 11 * 3600 + 200)
    #expect(profile.detector.slotMinutes == [0])                       // no half-hour bulletins seen
    for i in 0..<4 { profile.learn(start: hour + Double(i) * 3600 + 45 * 60 + 30, end: hour + Double(i) * 3600 + 46 * 60 + 30) }
    #expect(profile.detector.slotMinutes == [0, 45])                   // marked by "News got through"
}

@Test func bulletinMinutesSetByHandAreKept() {
    var profile = StationProfile()
    profile.detector.slotMinutes = [0, 30]; profile.slotMinutesByHand = true
    for i in 0..<20 { profile.learn(start: hour + Double(i) * 3600 + 30, end: hour + Double(i) * 3600 + 200) }
    #expect(profile.detector.slotMinutes == [0, 30])
}

@Test func streamsWithoutNewsNeverMute() {
    var dance = Station(name: "Radio 1 Dance", serviceId: "bbc_radio_one_dance", poolId: "1", kind: .music)
    #expect(dance.mutesNews)
    dance.news = false
    #expect(!dance.mutesNews)
    #expect(!SessionSettings(station: dance, profile: StationProfile()).muteNews)
    let card = RemoteState.NewsItem.describe(StationProfile(), kind: .music, hasNews: false, earlier: false, ambience: "silence")
    #expect(!card.available && !card.on)
}

@Test func untestedStationsStartCautious() throws {
    let catalogue = try Catalogue.load(from: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../Data/stations.json").standardized)
    let two = try #require(catalogue.station("bbc_radio_two")), six = try #require(catalogue.station("bbc_6music"))
    let cautious = StationProfile.fresh(for: two), usual = StationProfile.fresh(for: six)
    #expect(cautious.shadowMode && cautious.detector.identOnly)
    #expect(!usual.shadowMode && !usual.detector.identOnly && usual.muteNews)
    #expect(!StationProfile.fresh(for: try #require(catalogue.station("bbc_radio_one_dance"))).muteNews)
}

@Test func newsbeatOpensAndSignsOffAsBroadcast() {
    // Radio 1, 2 November 10:30 UTC (on-device transcript).
    let names = ["newsbeat", "news beat", "newsbeats", "news beats", "newsby"]
    let bulletin = [SpokenPhrase(start: 31.8, end: 32.4, text: " Charlie and "), SpokenPhrase(start: 32.4, end: 32.9, text: "Jerry are "),
                    SpokenPhrase(start: 32.9, end: 33.3, text: "next and "), SpokenPhrase(start: 33.3, end: 35.3, text: "now the news with Callum Leslie."),
                    SpokenPhrase(start: 35.3, end: 35.6, text: " Radio "), SpokenPhrase(start: 35.6, end: 36.3, text: "One."),
                    SpokenPhrase(start: 36.3, end: 37.2, text: " Newsbeat."),
                    SpokenPhrase(start: 148.8, end: 150.5, text: " King Kenny as well, talking to "),
                    SpokenPhrase(start: 150.5, end: 151.2, text: "news beat the "), SpokenPhrase(start: 151.2, end: 152.2, text: "final episode, more than "),
                    SpokenPhrase(start: 213.9, end: 214.8, text: "on Rangers in the "), SpokenPhrase(start: 214.8, end: 215.1, text: "final."),
                    SpokenPhrase(start: 215.1, end: 215.5, text: " This is "), SpokenPhrase(start: 215.5, end: 216.1, text: "news beat at "),
                    SpokenPhrase(start: 216.1, end: 217.0, text: "1033."),
                    SpokenPhrase(start: 219.7, end: 221.0, text: " When you cozied up on the ")]
    #expect(NewsPhrases.handover(in: bulletin, names: names) == 32.9)
    #expect(NewsPhrases.opening(in: bulletin, names: names) == 35.6)
    #expect(NewsPhrases.signOff(in: bulletin, after: 80, names: names) == 217.0)      // not "talking to news beat"
    let trail = [SpokenPhrase(start: 219.0, end: 220.3, text: "you can hear one of those guys on Newsbeat with "),
                 SpokenPhrase(start: 220.3, end: 221.0, text: "Jordan at 1245.")]
    #expect(NewsPhrases.signOff(in: trail, names: names) == 221.0)
}

@Test func latestNewsIsAHandoverAndStationIdentsAreNot() {
    #expect(NewsPhrases.handover(in: [SpokenPhrase(start: 30, end: 33, text: "let's get the latest news from Callum Leslie.")]) == 30)
    let ident = [SpokenPhrase(start: 20, end: 24, text: "It's very nearly a quarter past 11:00. This is BBC Radio 3,")]
    #expect(NewsPhrases.opening(in: ident) == nil && NewsPhrases.handover(in: ident) == nil)
    // Radio 3's one o'clock news.
    #expect(NewsPhrases.opening(in: [SpokenPhrase(start: 33, end: 36, text: "After the latest BBC News, at one o'clock with John Hammond.")]) == 33)
}

@Test func savedStationListsGainNewNewsNames() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let template = "https://example/{poolId}/{serviceId}/{bitrate}"
    let shipped = #"{"urlTemplate": "\#(template)", "stations": [{"name": "Radio 1", "serviceId": "bbc_radio_one", "poolId": "1", "kind": "music", "newsNames": ["newsbeat", "news beat"]}]}"#
    let saved = #"{"urlTemplate": "\#(template)", "stations": [{"name": "Radio 1", "serviceId": "bbc_radio_one", "poolId": "2", "kind": "music", "newsNames": ["newsbeat", "my own"]}]}"#
    try shipped.write(to: folder.appendingPathComponent("shipped.json"), atomically: true, encoding: .utf8)
    try saved.write(to: folder.appendingPathComponent("saved.json"), atomically: true, encoding: .utf8)
    let merged = try Catalogue.loadEditable(bundled: folder.appendingPathComponent("shipped.json"), editable: folder.appendingPathComponent("saved.json"))
    #expect(merged.stations[0].newsNames == ["newsbeat", "my own", "news beat"])
    #expect(merged.stations[0].poolId == "2")
}

@Test func longBulletinsOpenAtTheirUKTimeAndRunTheirLength() {
    var d = NewsDetector()
    d.longBulletins = [LongBulletin(at: "12:45", minutes: 15)]
    let winter: Double = 1_793_623_500          // 2026-11-02 12:45 UTC, which is 12:45 in the UK
    let summer: Double = 1_783_165_500          // 2026-07-04 11:45 UTC, which is 12:45 BST
    #expect(d.longBulletin(near: winter + 30) != nil && d.longBulletin(near: summer + 30) != nil)
    #expect(d.longBulletin(near: winter + 3600) == nil && d.longBulletin(near: summer - 3600 + 30) == nil)
    #expect(d.maxMute(forBlockAt: winter + 30) == 1020 && d.maxMute(forBlockAt: winter + 1800) == 480)

    for s in samples(from: winter + 30, speech: true, seconds: 120) { d.ingest(s) }
    #expect(d.openBlock?.start == winter + 30)
    for s in samples(from: winter + 150, speech: false, seconds: 15) { d.ingest(s) }     // a song clip in a report
    for s in samples(from: winter + 165, speech: true, seconds: 600) { d.ingest(s) }     // past the usual longest mute
    #expect(d.openBlock?.start == winter + 30)
    for s in samples(from: winter + 765, speech: false, seconds: 40) { d.ingest(s) }     // music returns
    #expect(d.openBlock == nil && d.blocks.count == 1 && d.blocks[0].doubtful == false && !d.blocks[0].timedOut)
}
