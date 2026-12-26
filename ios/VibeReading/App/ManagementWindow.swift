import SwiftUI

/// 保留来源页面，编辑和预览在同一个表单窗口内进退。
struct ManagementWindow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack { content() }
            .presentationSizing(.form)
    }
}
