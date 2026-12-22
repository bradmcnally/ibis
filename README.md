# Ibis

Ibis is a native macOS app for restoring scanned books and PDFs.

![Ibis restoration workspace on macOS](/Assets/Ibis.png)

## Quick start

**Requires:** an Apple Silicon Mac running macOS 14 or later.

1. Open Ibis and select a PDF. Start editing the first page while Ibis analyzes the rest.
2. Review the recommended edits.
3. Adjust individual pages as needed and approve the finished pages.
4. Save an Ibis project to keep your edits. Export a restored PDF when ready.

### Use the inspector

| Section | What it does |
| --- | --- |
| Presets | Start from the recommendation, a built-in treatment, or a saved preset. Ibis recommends a treatment based on whether each page contains text, drawings, photographs, or mixed content. |
| Paper | Correct color casts, uneven lighting, binding shadows, paper texture, and ink density. |
| Geometry & Crop | Straighten, correct mild page bend, or trim scanner borders. |
| Image & Photographs | Adjust contrast, color, descreening, exposure, and sharpening. |

Drawings are treated conservatively by default to preserve intentional paper texture. Changed labels use the system accent color. Double-click any adjustment's label or value to reset that property to its recommendation.

### Protect important regions

On pages combining text with photographs or sketches, use **Regions** mode to inspect automatic protection.

If a region needs a different treatment, draw a rectangle and assign it to **Photo**, **Sketch**, or **Paper**. These overrides let Ibis clean surrounding paper without applying the same treatment to artwork.


### Save and export

- **File → Save:** creates an `.ibis` project containing restoration settings, regions, and approval status. It references the original PDF, so keep both files. Future edits autosave to the project.
- **File → Export PDF…:** creates a new, restored PDF at the chosen image quality and resolution. Optionally preserve or recognize searchable text.

You can reopen an Ibis project later and continue editing without starting over.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Open / Save / Export | ⌘O / ⌘S / ⌘E |
| Find page content | ⌘F |
| Navigate pages or spreads | Arrow keys |
| Approve / mark needs review | ⌘Return |
| Focus mode | Tab |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Zoom in / out | + / − (with or without ⌘) |
| Fit to window | ⌘0 |
| Zoom around the pointer | ⌘ + scroll |
| Pan | Space + drag, or middle-button drag |

Use **View → Page Layout** to switch between single pages and spreads.

## How restoration works

Ibis uses local image processing, PDFKit/Core Graphics, and Vision OCR. Recommendations and region detection are heuristic, so review results before exporting. Unusual layouts, faint marks, and drawings on paper similar to the surrounding page may need manual protection.

Edits are non-destructive in the project. Export reconstructs the PDF from restored page images and, optionally, searchable text. Original PDF links, annotations, bookmarks, and metadata are not guaranteed to survive export.

Open **Help → Ibis Help** for detailed controls, recovery instructions, and export options.

## Build from source

Install Xcode or its command-line tools, then run from the repository root:

```bash
./build.sh
open outputs/Ibis.app
```

The script builds an Apple Silicon app and signs it locally with an ad-hoc signature. The application uses SwiftUI and AppKit, with no third-party runtime dependencies.

Run `./test.sh` for all regressions, `./test.sh --benchmark 500` for the optional book benchmark, or `./release.sh` to test and package both archives.

The tests generate a seven-page PDF and compare synthetic scans against v0.46 reference images. The benchmark measures time to the first editable page, analysis and resume time, thumbnail retention, and peak memory using vector text. Scanned books may take longer.

Set the release number in `VERSION`. The release script writes source and macOS ZIPs to `outputs/`. If Xcode cannot compile the layered icon, the build uses a static PNG export.

Project format 2 saves analysis progress. Ibis reads format 1 projects and writes format 2 on save. Older releases cannot reopen the updated files.

## License and credits

Ibis is released under the [MIT License](LICENSE). Third-party materials retain their respective licenses.