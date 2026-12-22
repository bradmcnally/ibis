import Foundation

enum PageLayout: String, CaseIterable, Identifiable {
  case single = "Single Page"
  case spreads = "Spreads"
  case cover = "Spreads with Cover"

  var id: String { rawValue }
  var isSpread: Bool { self != .single }

  func indices(containing selected: Int, count: Int) -> [Int] {
    guard selected >= 0, selected < count else { return [] }
    if self == .single || (self == .cover && selected == 0) { return [selected] }
    let offset = self == .cover ? 1 : 0
    let first = offset + ((selected - offset) / 2) * 2
    return Array(first..<min(first + 2, count))
  }

  func adjacent(to selected: Int, count: Int, direction: Int) -> Int? {
    let visible = indices(containing: selected, count: count)
    guard let first = visible.first, let last = visible.last, direction != 0 else { return nil }
    let candidate = direction < 0 ? first - 1 : last + 1
    guard candidate >= 0, candidate < count else { return nil }
    return indices(containing: candidate, count: count).first
  }
}
