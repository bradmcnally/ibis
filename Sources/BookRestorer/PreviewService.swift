import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PagePreview {
  let original: CGImage
  // Restoration and bend correction are independent of the final angle.
  let rawRestored: CGImage
  let preRotationOriginal: CGImage
  let preRotationRestored: CGImage
  let alignedOriginal: CGImage
  let uncroppedOriginal: CGImage
  let uncroppedRestored: CGImage
  let restored: RestorationPreview
  let settings: Adjustments
}

extension Studio {
  func refresh(debounce: Bool = true) {
    guard let url, pages.indices.contains(selected) else { return }
    previewTask?.cancel()
    revision += 1
    let token = revision
    let indices = visibleIndices
    let pinned = Set(indices)
    var displayed: [Int: PagePreview] = [:]
    for index in indices {
      if let cached = previewCache.access(index),
        cached.settings == pages[index].current || previews[index] != nil
      {
        displayed[index] = cached
      }
    }
    // Recent pages become visible synchronously, before the renderer runs.
    previews = displayed
    placeholderTask?.cancel()
    placeholders = placeholders.filter { pinned.contains($0.key) }
    if let thumbnails {
      let missing = indices.filter { displayed[$0] == nil && placeholders[$0] == nil }
      placeholderTask = Task { [weak self] in
        for index in missing {
          guard let image = await thumbnails.image(index), !Task.isCancelled,
            self?.revision == token
          else { return }
          if self?.previews[index] == nil { self?.placeholders[index] = image }
        }
      }
    }
    let visibleRequests = indices.filter { !hasCachedPreview($0) }
    processing = !visibleRequests.isEmpty
    let neighbors = layout.neighborIndices(containing: selected, count: pages.count).filter {
      !hasCachedPreview($0)
    }
    let requests = (visibleRequests + neighbors).map { index in
      (index: index, settings: pages[index].current, cached: previewCache.peek(index))
    }
    guard !requests.isEmpty else {
      previewTask = nil
      return
    }
    // One cancellable worker. Visible requests always precede prefetching;
    // only slider edits are debounced, never page navigation.
    previewTask = Task.detached(priority: .userInitiated) { [weak self] in
      if debounce && !visibleRequests.isEmpty {
        do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
      }
      let document = CGPDFDocument(url as CFURL)
      for request in requests {
        guard !Task.isCancelled else { return }
        do {
          let result = try autoreleasepool {
            try PagePreview.render(
              url: url, index: request.index, settings: request.settings, cached: request.cached,
              document: document)
          }
          try Task.checkCancellation()
          let keepGoing = await MainActor.run { [weak self] in
            guard let self, self.revision == token, self.pages.indices.contains(request.index),
              self.pages[request.index].current == request.settings
            else { return false }
            self.previewCache.insert(result, at: request.index, keeping: pinned)
            if pinned.contains(request.index) {
              self.previews[request.index] = result
              self.processing = indices.contains {
                self.previews[$0]?.settings != self.pages[$0].current
              }
            }
            return true
          }
          if !keepGoing { return }
        } catch is CancellationError { return } catch {
          // A failed speculative render should not interrupt review.
          if pinned.contains(request.index) {
            await MainActor.run { [weak self] in
              guard let self, self.revision == token else { return }
              self.processing = false
              self.error = error.localizedDescription
            }
            return
          }
        }
      }
      await MainActor.run { [weak self] in
        guard let self, self.revision == token else { return }
        self.previewTask = nil
        if self.pages.count > 1 && neighbors.isEmpty
          && !self.layout.neighborIndices(containing: self.selected, count: self.pages.count)
            .allSatisfy({ self.hasCachedPreview($0) })
        {
          self.refresh(debounce: false)
        }
      }
    }
  }

}
