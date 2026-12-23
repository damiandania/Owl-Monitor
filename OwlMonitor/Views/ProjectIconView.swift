import SwiftUI

/// Shows the project's favicon if one exists in the folder — or was downloaded from its running server — else
/// the framework's SF Symbol. The favicon is the project's own picture and keeps its colours; the symbol
/// takes whatever foreground its context gives it (the accent colour in the sidebar).
struct ProjectIconView: View {
    let project: Project
    var size: CGFloat = 20

    var body: some View {
        // Reading the revision makes this view redraw when an icon is downloaded (the lookup below is cached).
        let _ = FaviconStore.shared.revision
        if let image = FaviconStore.favicon(for: project.path) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            // An icon box of a given size, not text: the symbol scales to fit it.
            Image(systemName: project.framework.symbolName)
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.9, height: size * 0.9)
                .frame(width: size, height: size)
        }
    }
}
