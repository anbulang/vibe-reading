import PencilKit

struct InkAttachment: Identifiable, Codable, Sendable, Equatable {
    var id = UUID()
    let page: PageKey
    let region: CGRect
    let geometry: PageGeometry
    let drawingData: Data
    var recognizedText: String?
    // 旧版套索副本没有识别偏好。核对时主动留空的副本只保留原迹，不能再回填或发送识别文字。
    var inkOnly: Bool?

    var valid: Bool {
        !page.bookID.isEmpty && page.index >= 0 && geometry.valid && !region.isEmpty && !region.isInfinite
            && geometry.crop.contains(region) && !drawingData.isEmpty
    }

    static func copy(from drawing: PKDrawing, indices: IndexSet, page: PageKey, geometry: PageGeometry) throws -> Self {
        let strokes = drawing.strokes
        guard !indices.isEmpty, indices.allSatisfy({ strokes.indices.contains($0) }) else { throw LibraryError.damaged }
        let selected = indices.map { strokes[$0] }
        guard selected.allSatisfy({ StrokeSelection.contains($0, geometry: geometry) }) else { throw LibraryError.damaged }
        return try copy(validatedStrokes: selected, page: page, geometry: geometry)
    }

    /// 圈选核对整笔，章节建议核对蒙版后的可见路径。两者都保留原笔和蒙版。
    static func copy(validatedStrokes: [PKStroke], page: PageKey, geometry: PageGeometry) throws -> Self {
        guard !validatedStrokes.isEmpty else { throw LibraryError.damaged }
        let copy = PKDrawing(strokes: validatedStrokes)
        let region = copy.bounds.applying(geometry.canvasToPage).intersection(geometry.crop)
        let attachment = Self(page: page, region: region, geometry: geometry, drawingData: copy.dataRepresentation())
        guard attachment.valid else { throw LibraryError.damaged }
        return attachment
    }
}
