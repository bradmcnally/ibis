import AppKit
import SwiftUI

/// Selection behavior is independent of the scroll container and row layout.
enum SidebarSelection {
  static func afterClick(
    _ clicked: Int, visible: [Int], selected: Set<Int>,
    anchor: Int, command: Bool, shift: Bool
  ) -> Set<Int> {
    guard let clickedIndex = visible.firstIndex(of: clicked) else { return selected }
    let visibleSelection = selected.intersection(visible)
    if shift, let anchorIndex = visible.firstIndex(of: anchor) {
      let range = Set(visible[min(anchorIndex, clickedIndex)...max(anchorIndex, clickedIndex)])
      return command ? visibleSelection.union(range) : range
    }
    if command {
      var result = visibleSelection
      if result.contains(clicked) {
        // Keep at least one page selected.
        if result.count > 1 { result.remove(clicked) }
      } else {
        result.insert(clicked)
      }
      return result
    }
    return [clicked]
  }
}

/// A single scroll view with stable, explicitly sized page rows. SwiftUI List
/// uses auto-sizing NSTableCellViews on macOS; removing those row hosts also
/// removes the constraint-reentry path that was crashing during review filtering.
struct SidebarThumbnailList: View {
  @ObservedObject var model: Studio

  var heading: String {
    model.reviewFilter == "All" ? "Pages" : model.reviewFilter
  }

  var body: some View {
    GeometryReader { geometry in
      let width = max(24, geometry.size.width - 20)
      VStack(spacing: 0) {
        Text(heading)
          .font(.caption.weight(.semibold))
          .foregroundStyle(.secondary)
          .frame(width: max(12, width - 12), alignment: .leading)
          .padding(.vertical, 4)
          .frame(maxWidth: .infinity)
          .accessibilityAddTraits(.isHeader)
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(spacing: 4) {
              ForEach(model.filteredPages) { page in
                thumbnailRow(page, width: width)
                  .id(page.id)
              }
            }
            .frame(width: width)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity)
          }
          .modifier(PanelScrollChrome())
          .onChange(of: model.selected) { _, id in
            guard model.filteredPages.contains(where: { $0.id == id }) else { return }
            reader.scrollTo(id)
          }
          .onChange(of: model.reviewFilter) { _, filter in
            // Scroll only after the new filtered rows are in the tree.
            DispatchQueue.main.async {
              guard model.reviewFilter == filter else { return }
              if model.filteredPages.contains(where: { $0.id == model.selected }) {
                reader.scrollTo(model.selected)
              } else if let first = model.filteredPages.first {
                reader.scrollTo(first.id, anchor: .top)
              }
            }
          }
        }
      }
    }
  }

  private func thumbnailRow(_ page: PageEntry, width: CGFloat) -> some View {
    let imageWidth = max(12, width - 12)

    let selected = model.selectedIndices.contains(page.id)
    return Button {
      let flags = NSEvent.modifierFlags
      let ids = SidebarSelection.afterClick(
        page.id, visible: model.filteredPages.map(\.id),
        selected: Set(model.selectedIndices), anchor: model.selected,
        command: flags.contains(.command), shift: flags.contains(.shift))
      model.selectBatch(ids)
    } label: {
      VStack(spacing: 5) {
        ThumbnailView(cache: model.thumbnails, index: page.id)
          .frame(width: imageWidth)
          .overlay { Rectangle().strokeBorder(.quaternary, lineWidth: 1) }
          .overlay(alignment: .bottomTrailing) {
            if page.reviewed { SidebarApprovalBadge(size: 20).padding(6) }
          }
          .accessibilityHidden(true)
        HStack(spacing: 4) {
          Text("\(page.id+1)").monospacedDigit()
          if page.modified {
            Image(systemName: "circle.fill").font(.system(size: 5))
          }
        }
        .font(.caption)
        .foregroundStyle(
          selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary
        )
        .accessibilityHidden(true)
      }
      .padding(6)
      .frame(width: width)
      .background {
        if selected {
          RoundedRectangle(cornerRadius: 7)
            .fill(Color(nsColor: .selectedContentBackgroundColor))
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(
      "Page \(page.id+1), \(page.current.kind.rawValue)\(page.modified ? ", adjusted":"")\(page.reviewed ? ", approved":"")"
    )
    .accessibilityAddTraits(selected ? [.isSelected] : [])
  }
}

struct SidebarApprovalBadge: View {
  let size: CGFloat
  var body: some View {
    Image(systemName: "checkmark")
      .font(.system(size: size * 0.52, weight: .bold))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(Color(nsColor: .systemGreen), in: Circle())
      .overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1) }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
