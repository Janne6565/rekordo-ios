import SwiftUI

/// Full pages side by side. A plain scroll view rather than a paged tab view, which cuts the pages
/// off at the status bar.
struct Pager<Page: View>: View {
    var ids: [String]
    @Binding var current: String
    @ViewBuilder var page: (String) -> Page
    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) { ForEach(ids, id: \.self) { page($0).containerRelativeFrame(.horizontal).accessibilityHidden($0 != current) } }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging).scrollIndicators(.hidden).scrollDisabled(ids.count < 2)
        .scrollPosition(id: .init(get: { current }, set: { if let id = $0 { current = id } }), anchor: .center)
    }
}
