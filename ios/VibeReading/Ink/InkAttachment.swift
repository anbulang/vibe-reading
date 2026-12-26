import PencilKit

struct InkAttachment: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    let page: PageKey
    let region: CGRect
    let geometry: PageGeometry
    let drawingData: Data
    var recognizedText: String?

    var valid: Bool {
        !page.bookID.isEmpty && page.index >= 0 && geometry.valid && !region.isEmpty && !region.isInfinite
            && geometry.crop.contains(region) && !drawingData.isEmpty
    }

    static func copy(from drawing: PKDrawing, indices: IndexSet, page: PageKey, geometry: PageGeometry) throws -> Self {
        let strokes = drawing.strokes
        guard !indices.isEmpty, indices.allSatisfy({ strokes.indices.contains($0) }) else { throw LibraryError.damaged }
        let selected = indices.map { strokes[$0] }
        guard selected.allSatisfy({ StrokeSelection.contains($0, geometry: geometry) }) else { throw LibraryError.damaged }
        let copy = PKDrawing(strokes: selected)
        let region = copy.bounds.applying(geometry.canvasToPage).intersection(geometry.crop)
        let attachment = Self(page: page, region: region, geometry: geometry, drawingData: copy.dataRepresentation())
        guard attachment.valid else { throw LibraryError.damaged }
        return attachment
    }
}
