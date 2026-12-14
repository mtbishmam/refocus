import Foundation

public enum EntertainmentSiteDefaults {
    /// A deliberately small, offline set for the services the user actually uses.
    /// Stremio is an app trigger and is matched by its verified bundle ID in the app layer.
    public static let rules = BrowserLimitSettings.normalizedDomains(
        [
            // MangaFire
            "mangafire.to",
            // Re:Anime and its known mirrors
            "reanime.bz", "reanime.cz", "reanime.to", "reanime.wtf",
            // AniKoto and its known mirrors
            "anikoto.cx", "anikoto.site", "anikototv.bz", "anikototv.to",
            // AnimePahe and its known mirrors
            "animepahe.com", "animepahe.ng", "animepahe.org", "animepahe.pw",
            "animepahe.ru", "animepahe.si", "animepahe.ws", "animepahetv.to",
            // AnimeKai
            "animekai.be",
            // General YouTube (not only Shorts)
            "youtube.com", "youtu.be", "youtube-nocookie.com"
        ]
    )
}
