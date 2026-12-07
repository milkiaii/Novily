import SwiftUI

/// A book cover at the usual 2:3 shape, with a colored placeholder showing the title when there is no image.
struct CoverView: View {
    let data: Data?
    let title: String

    var body: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay {
                // A filled image is larger than its frame; it must not catch taps meant for a neighbor.
                Group {
                    if let data, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            LinearGradient(colors: [.indigo, .purple],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                            Text(title)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(8)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }
}

/// A cover with its title and reading progress underneath, used in horizontal shelves.
struct ShelfItem: View {
    let novel: Novel

    var body: some View {
        if novel.isDeleted || novel.modelContext == nil {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                CoverView(data: novel.coverData, title: novel.title)
                Text(novel.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if novel.readFraction > 0 {
                    ProgressView(value: novel.readFraction)
                        .tint(.accentColor)
                }
            }
            .frame(width: 112)
        }
    }
}

/// A titled horizontal row of books.
struct Shelf: View {
    let title: String
    let novels: [Novel]

    var body: some View {
        if !novels.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(novels) { novel in
                            NavigationLink(value: novel) {
                                ShelfItem(novel: novel)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            }
        }
    }
}
