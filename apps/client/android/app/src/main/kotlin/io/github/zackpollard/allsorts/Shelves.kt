package io.github.zackpollard.allsorts

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.MediaStore
import android.util.LruCache
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.LibraryResult
import androidx.media3.session.MediaConstants
import androidx.media3.session.MediaLibraryService.LibraryParams
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSession.MediaItemsWithStartPosition
import androidx.media3.session.SessionError
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors

/** What holds the four places at the top. */
private const val ROOT = "root"

/** How many of the entries that were shown last still have a name here when somebody chooses one. */
private const val KNOWN = 1_000

/** When to say what is wrong. Media3 takes that back at once, and of two states that quick Android often passes on only the last. */
private val TELL_AT_MS = listOf(0L, 500L)

/** Why Dart had nothing to show or to play, by a name of `MediaProblem`, with a sentence for whoever drives. */
class NoAnswer(val problem: String, val sentence: String) : Exception(sentence)

/** The signs for what the app itself has in the lists, by the names of `MediaWord`. White ones, which a car colours. */
private val SIGNS = mapOf(
    "home" to R.drawable.sign_home,
    "library" to R.drawable.sign_library,
    "playlists" to R.drawable.sign_playlist,
    "books" to R.drawable.sign_book,
    "onDevice" to R.drawable.sign_phone,
    "albums" to R.drawable.sign_album,
    "artists" to R.drawable.sign_artist,
    "genres" to R.drawable.sign_genre,
    "favorites" to R.drawable.sign_favorite,
    "shuffle" to R.drawable.sign_shuffle,
    "everything" to R.drawable.sign_shuffle,
    "mix" to R.drawable.sign_mix,
    "goOn" to R.drawable.sign_play,
    "inOrder" to R.drawable.sign_play,
    "fromStart" to R.drawable.sign_replay,
)

/** What a car or anything else that draws them itself gets of the places and things to play. All of it comes from Dart. */
@OptIn(UnstableApi::class)
open class Shelves(private val app: Context, private val outside: Outside) : MediaLibrarySession.Callback {
    private val known = LruCache<String, MediaItem>(KNOWN)

    /** The places that somebody has looked into. */
    private val opened = mutableSetOf<String>()

    private val main = Handler(Looper.getMainLooper())

    /** What was looked for last, because Media3 asks how much there is before it asks for it. */
    private var search: Pair<String, ListenableFuture<List<MediaItem>>>? = null

    /**
     * Answered without Dart, because whoever asks stands still until then. Bluetooth looks into every app as soon as the phone is
     * on, and is sent away: the program would begin each time for a list that hardly any car shows.
     */
    override fun onGetLibraryRoot(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<MediaItem>> = Futures.immediateFuture(
        if (browser.uid == Process.BLUETOOTH_UID) {
            LibraryResult.ofError(SessionError.ERROR_NOT_SUPPORTED)
        } else {
            LibraryResult.ofItem(newPlace(ROOT, name = null), null)
        },
    )

    /** A car hears of changes in all it has open. One of the old kind, as all are so far, loads the list by itself at first. */
    override fun onSubscribe(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        parentId: String,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> {
        if (browser.controllerVersion != MediaSession.ControllerInfo.LEGACY_CONTROLLER_VERSION) {
            session.notifyChildrenChanged(browser, parentId, Int.MAX_VALUE, params)
        }
        return Futures.immediateFuture(LibraryResult.ofVoid())
    }

    /** Something else is in the place with this [id] by now, or in all of them. */
    fun renew(session: MediaLibrarySession, id: String?) {
        // That nobody is signed in would else stay over everything, on the phone too, until a car asks for a list again.
        session.clearReplicatedLibraryError()
        (if (id == null) opened.toList() else listOf(id)).forEach { session.notifyChildrenChanged(it, Int.MAX_VALUE, null) }
    }

    /** Why there is nothing to hear. A car shows it for a moment. */
    fun tell(session: MediaSession, why: NoAnswer) = TELL_AT_MS.forEach { main.postDelayed({ session.sendError(sayWhy(why)) }, it) }

    fun close() = main.removeCallbacksAndMessages(null)

    override fun onGetChildren(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        parentId: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> {
        opened += parentId
        return answer(outside.askTree("open", parentId.takeIf { it != ROOT }, ::readList), page, pageSize) { why ->
            // A car says this over its whole screen. There is nothing else to do in it then.
            if (why.problem == "signedOut") {
                return@answer LibraryResult.ofError(sayWhy(why))
            }

            // An empty list leaves everybody guessing, and not every car shows what a mistake was. This one asks again when chosen.
            LibraryResult.ofItemList(listOf(newPlace(parentId, why.sentence)), null)
        }
    }

    override fun onGetItem(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        mediaId: String,
    ): ListenableFuture<LibraryResult<MediaItem>> = Futures.immediateFuture(
        known[mediaId]?.let { LibraryResult.ofItem(it, null) } ?: LibraryResult.ofError(SessionError.ERROR_BAD_VALUE),
    )

    override fun onSearch(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<Void>> {
        val found = find(query)
        found.addListener(
            { session.notifySearchResultChanged(browser, query, runCatching { found.get().size }.getOrDefault(0), params) },
            MoreExecutors.directExecutor(),
        )
        return Futures.immediateFuture(LibraryResult.ofVoid())
    }

    override fun onGetSearchResult(
        session: MediaLibrarySession,
        browser: MediaSession.ControllerInfo,
        query: String,
        page: Int,
        pageSize: Int,
        params: LibraryParams?,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> =
        answer(search?.takeIf { it.first == query }?.second ?: find(query), page, pageSize) { why ->
            tell(session, why)
            LibraryResult.ofError(sayWhy(why))
        }

    private fun find(query: String) = outside.askTree("search", query, ::readList).also { search = query to it }

    private fun answer(
        list: ListenableFuture<List<MediaItem>>,
        page: Int,
        pageSize: Int,
        explain: (NoAnswer) -> LibraryResult<ImmutableList<MediaItem>>,
    ): ListenableFuture<LibraryResult<ImmutableList<MediaItem>>> = Futures.catching(
        Futures.transform(list, { all -> LibraryResult.ofItemList(takePage(all, page, pageSize), null) }, MoreExecutors.directExecutor()),
        NoAnswer::class.java,
        { explain(it) },
        MoreExecutors.directExecutor(),
    )

    /** Somebody chose an entry, or said something. [StandIn] hands it on to Dart, and shows this until that plays. */
    override fun onSetMediaItems(
        mediaSession: MediaSession,
        controller: MediaSession.ControllerInfo,
        mediaItems: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ): ListenableFuture<MediaItemsWithStartPosition> {
        val chosen = mediaItems.first()
        return Futures.immediateFuture(MediaItemsWithStartPosition(listOf(known[chosen.mediaId] ?: nameByWords(chosen)), 0, C.TIME_UNSET))
    }

    /** What somebody said, or our own name for an entry that a car has from before this program began. */
    private fun nameByWords(chosen: MediaItem): MediaItem {
        val words = chosen.requestMetadata.searchQuery?.ifEmpty { null } ?: app.applicationInfo.loadLabel(app.packageManager)
        return chosen.buildUpon().setMediaMetadata(MediaMetadata.Builder().setTitle(words).build()).build()
    }

    private fun readList(said: Any?) = (said as List<*>).map { entry ->
        newEntry(entry as Map<*, *>).also { known.put(it.mediaId, it) }
    }

    private fun newEntry(said: Map<*, *>): MediaItem {
        val opens = said["opens"] == true
        val sign = SIGNS[said["sign"]]
        val looks = Bundle()
        looks.putInt(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_SINGLE_ITEM, chooseStyle(isTile = said["isTile"] == true, isSign = sign != null, opens))
        (said["heading"] as String?)?.let { looks.putString(MediaConstants.EXTRAS_KEY_CONTENT_STYLE_GROUP_TITLE, it) }
        (said["progress"] as Double?)?.let {
            looks.putInt(MediaConstants.EXTRAS_KEY_COMPLETION_STATUS, nameProgress(it))
            looks.putDouble(MediaConstants.EXTRAS_KEY_COMPLETION_PERCENTAGE, it)
        }
        val about = MediaMetadata.Builder()
            .setTitle(said["title"] as String)
            .setArtist((said["detail"] as String).ifEmpty { null })
            .setArtworkUri(sign?.let(::findSign) ?: (said["picture"] as String?)?.let { Pictures.find(app, it) })
            .setIsBrowsable(opens)
            .setIsPlayable(!opens)
            .setExtras(looks)
            .build()
        return MediaItem.Builder().setMediaId(said["id"] as String).setMediaMetadata(about).build()
    }

    private fun newPlace(id: String, name: String?) = MediaItem.Builder()
        .setMediaId(id)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(name).setIsBrowsable(true).setIsPlayable(false).build())
        .build()

    private fun findSign(sign: Int): Uri = Uri.Builder()
        .scheme(ContentResolver.SCHEME_ANDROID_RESOURCE)
        .authority(app.packageName)
        .appendPath(app.resources.getResourceTypeName(sign))
        .appendPath(app.resources.getResourceEntryName(sign))
        .build()
}

fun <T> takePage(all: List<T>, page: Int, pageSize: Int) = all.chunked(pageSize).getOrNull(page).orEmpty()

/** How a car draws one entry: by its picture, or as a line, where a sign is smaller than a picture. */
@OptIn(UnstableApi::class)
fun chooseStyle(isTile: Boolean, isSign: Boolean, opens: Boolean) = when {
    isTile -> MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_GRID_ITEM
    isSign && opens -> MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_CATEGORY_LIST_ITEM
    else -> MediaConstants.EXTRAS_VALUE_CONTENT_STYLE_LIST_ITEM
}

@OptIn(UnstableApi::class)
fun nameProgress(progress: Double) = when {
    progress <= 0 -> MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_NOT_PLAYED
    progress >= 1 -> MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_FULLY_PLAYED
    else -> MediaConstants.EXTRAS_VALUE_COMPLETION_STATUS_PARTIALLY_PLAYED
}

@OptIn(UnstableApi::class)
fun sayWhy(why: NoAnswer) = SessionError(
    when (why.problem) {
        "signedOut" -> SessionError.ERROR_SESSION_AUTHENTICATION_EXPIRED
        "serverAway" -> SessionError.ERROR_IO
        else -> SessionError.ERROR_UNKNOWN
    },
    why.sentence,
)

/** What somebody said, as far as Android made sense of it. */
fun readWish(item: MediaItem): Map<String, String?> {
    val said = item.requestMetadata
    return mapOf("words" to said.searchQuery) + mapOf(
        "song" to MediaStore.EXTRA_MEDIA_TITLE,
        "album" to MediaStore.EXTRA_MEDIA_ALBUM,
        "artist" to MediaStore.EXTRA_MEDIA_ARTIST,
        "playlist" to MediaStore.EXTRA_MEDIA_PLAYLIST,
        "genre" to MediaStore.EXTRA_MEDIA_GENRE,
    ).mapValues { (_, name) -> said.extras?.getString(name) }
}
