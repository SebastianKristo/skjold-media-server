#if os(macOS)
import SwiftUI

// Midlertidige sider (fylles ut i neste trinn).

struct MacDetailPage: View {
    let itemId: String
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacDetailPage") }
}

struct MacPersonPage: View {
    let personId: String
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacPersonPage") }
}

struct MacSearchPage: View {
    let query: String
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacSearchPage") }
}

struct MacCollectionsPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacCollectionsPage") }
}

struct MacCollectionPage: View {
    let collectionId: String
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacCollectionPage") }
}

struct MacForYouPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacForYouPage") }
}

struct MacFavoritesPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacFavoritesPage") }
}

struct MacDownloadsPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacDownloadsPage") }
}

struct MacCalendarPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacCalendarPage") }
}

struct MacRequestPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacRequestPage") }
}

struct MacPartyPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacPartyPage") }
}

struct MacLiveTVPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacLiveTVPage") }
}

struct MacFreeFilmsPage: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacFreeFilmsPage") }
}

struct MacSettingsScreen: View {
    let page: MacSettingsPage
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacSettingsScreen") }
}

struct MacCollectionsGrid: View {
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacCollectionsGrid") }
}

struct MacCollectionPicker: View {
    let item: ItemSummary
    var body: some View { WebEmptyState(systemImage: "hammer", title: "MacCollectionPicker") }
}

#endif
