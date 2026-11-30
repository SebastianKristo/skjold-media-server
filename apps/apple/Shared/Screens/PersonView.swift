import SwiftUI

struct PersonView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.layout) private var layout
    let personId: String

    @State private var person: PersonDetail?
    @State private var errorMessage: String?
    @State private var expandedBio = false

    var body: some View {
        Group {
            if let person {
                content(person)
            } else if let errorMessage {
                ErrorStateView(message: errorMessage) { Task { await load() } }
            } else {
                LoadingView()
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(person?.name ?? "")
        .inlineNavigationTitle()
        .task { await load() }
    }

    private func load() async {
        do {
            person = try await model.api.person(personId)
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: layout.posterWidth, maximum: layout.posterWidth * 1.35), spacing: layout.cardSpacing, alignment: .top)]
    }

    @ViewBuilder
    private func content(_ person: PersonDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 20) {
                    RemoteImage(url: model.api.imageURL(person.profileUrl, width: ImageWidth.profile), placeholderSymbol: "person.fill")
                        .frame(width: layout.castSize * 1.6, height: layout.castSize * 1.6)
                        .clipShape(Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(person.name)
                            .font(.largeTitle.weight(.bold))
                        if let knownFor = person.knownFor, !knownFor.isEmpty {
                            Text(knownFor).foregroundStyle(.secondary)
                        }
                        if let born = Format.date(person.birthday) {
                            Text("Født \(born)\(person.placeOfBirth.map { " i \($0)" } ?? "")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if let died = Format.date(person.deathday) {
                            Text("Død \(died)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, layout.gutter)

                if let bio = person.biography, !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bio)
                            .lineLimit(expandedBio ? nil : 5)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(expandedBio ? "Vis mindre" : "Vis mer") {
                            withAnimation { expandedBio.toggle() }
                        }
                        #if !os(tvOS)
                        .buttonStyle(.borderless)
                        #endif
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, layout.gutter)
                }

                if !person.items.isEmpty {
                    SectionTitle(title: "Filmer og serier")
                    LazyVGrid(columns: columns, alignment: .leading, spacing: layout.cardSpacing * 1.6) {
                        StaggeredForEach(person.items) { credit in
                            PosterCard(item: credit.summary, caption: credit.role.isEmpty ? nil : credit.role)
                        }
                    }
                    .padding(.horizontal, layout.gutter)
                }
            }
            .padding(.vertical, 20)
        }
    }
}
