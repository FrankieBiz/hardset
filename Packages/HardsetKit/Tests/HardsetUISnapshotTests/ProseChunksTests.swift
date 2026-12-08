import HardsetCore
import Testing

@testable import HardsetUI

/// The methodology and refusal sheets break the engine's disclosures into short paragraphs. They may
/// only split them: every sentence a source states must reach the screen, word for word and in its
/// order, or the sheet would stop being the disclosure the arithmetic generated. These pin that
/// against every source the app discloses, so a split that drops or rewords a statement fails here.
@MainActor
@Suite("Disclosure prose is split, never reworded")
struct ProseChunksTests {
  private static let sources: [EvidenceSource] = [
    SetCounting.source, StrengthMath.epleySource, StrengthMath.measuredSource,
    ProgressionAnalyzer.source, VolumeAnalyzer.doseResponseSource, VolumeAnalyzer.targetSource,
  ]

  private static func collapsed(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  @Test func sentencesRebuildEverySourceExactly() {
    for source in Self.sources {
      for text in [source.methodology, source.validRange].compactMap({ $0 }) {
        #expect(
          ProseChunks.sentences(in: text).joined(separator: " ") == Self.collapsed(text),
          "\(source.id)")
        #expect(
          ProseChunks.paragraphs(in: text).joined(separator: " ") == Self.collapsed(text),
          "\(source.id)")
      }
    }
  }

  @Test func leadAndRestRebuildTheMethod() {
    for source in Self.sources {
      let split = ProseChunks.leadAndRest(source.methodology)
      #expect(
        ([split.lead] + split.rest).joined(separator: " ") == Self.collapsed(source.methodology),
        "\(source.id)")
    }
  }

  /// The rule a lifter came to read leads the counting sheet: all three weights in one sentence.
  @Test func theCountingRuleLeads() {
    let lead = ProseChunks.leadAndRest(SetCounting.source.methodology).lead
    #expect(lead.hasPrefix("A completed working set credits 1.0 set"))
    #expect(lead.contains("0.5 to each labelled indirect"))
    #expect(lead.contains("0 to each labelled stabilising"))
  }

  /// A citation inside a sentence does not end it.
  @Test func abbreviationsAndInitialsDoNotEndASentence() {
    let sentences = ProseChunks.sentences(in: SetCounting.source.methodology)
    #expect(sentences.contains { $0.contains("Pelland et al. (2025).") })
    #expect(ProseChunks.sentences(in: "Reynolds, J. M. and Gordon, T. J. agreed. Then. Done.").count == 3)
  }

  @Test func paragraphsHoldAtMostTwoSentences() {
    for source in Self.sources {
      for paragraph in ProseChunks.paragraphs(in: source.methodology) {
        #expect(ProseChunks.sentences(in: paragraph).count <= 2, "\(source.id)")
      }
    }
  }

  /// A line break in the source is always a paragraph break.
  @Test func lineBreaksAreKept() {
    #expect(ProseChunks.paragraphs(in: "One. Two.\n\nThree.") == ["One. Two.", "Three."])
  }

  /// The refusal whose limit is long folds it; the short ones show theirs in full.
  @Test func onlyTheLongLimitFolds() {
    let folding = HonestyCopy.refusals.filter {
      ProseChunks.sentences(in: $0.sourceLimit).count > RefusalsSheet.foldsAfterSentences
    }
    #expect(folding.map(\.id) == [ProgressionAnalyzer.source.id])
  }
}
