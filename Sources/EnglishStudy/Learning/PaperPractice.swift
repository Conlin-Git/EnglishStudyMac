import CryptoKit
import Foundation

extension PaperEntry {
  static func signature(of question: StudyQuestion, root: StudyQuestion) -> String {
    let fields =
      [
        question.kind, question.passage, question.prompt, question.answer,
        question.audioFile ?? "", question.skill, root.skill,
      ] + question.options
    let bytes = (try? JSONEncoder().encode(fields)) ?? Data()
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
  }
}

extension PracticeSheet {
  struct AudioTrack: Identifiable {
    let number: Int
    let file: String
    var id: Int { number }
  }

  func audioTracks(for available: [PlannedExercise]) -> [AudioTrack] {
    entries.enumerated().compactMap { index, entry in
      guard let item = available.first(where: { $0.id == entry.questionID && $0.root.id == entry.parentID }),
            StudyPlanner.isListening(item.question), let file = item.question.audioFile else { return nil }
      return AudioTrack(number: index + 1, file: file)
    }
  }

  func printedTranscript(of q: StudyQuestion) -> Bool {
    omitsListeningTranscript != true && StudyPlanner.isListening(q) && !q.passage.isEmpty
  }

  func remaining(in data: StudyData, now: Date = Date()) -> [PlannedExercise] {
    guard pendingPrint != true else { return [] }
    return entries.compactMap { e in
      guard
        !data.attempts.contains(where: {
          $0.questionID == e.questionID && $0.parentID == e.parentID
            && ($0.paperSheetID == id || Calendar.current.isDate($0.date, inSameDayAs: now))
        }),
        let root = data.questions.first(where: { $0.id == e.parentID }), root.isMistake,
        let q = data.questions.first(where: { $0.id == e.questionID }),
        !printedTranscript(of: q), StudyPlanner.aligned(q, with: root), StudyPlanner.canUse(q, data: data)
      else { return nil }
      if let signature = e.issuedSignature {
        guard signature == PaperEntry.signature(of: q, root: root) else { return nil }
      } else if q.correctedAt > created || root.correctedAt > created {
        return nil
      }
      return PlannedExercise(
        root: root, question: q, fresh: q.id != root.id && StudyPlanner.fresh(q, in: data, now: now),
        needsPaperComparison: e.issuedSignature == nil
      )
    }
  }
}
