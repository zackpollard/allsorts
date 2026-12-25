package io.github.zackpollard.allsorts

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy

/**
 * For what the server makes on the way and sends in one go. When its line breaks, Media3 would play what it has, load the
 * same address from its beginning and play that. This has it say that it failed instead, once it has played what it has.
 * The app then asks for the right place.
 */
@OptIn(UnstableApi::class)
class OneWay : DefaultLoadErrorHandlingPolicy() {
    override fun getRetryDelayMsFor(error: LoadErrorHandlingPolicy.LoadErrorInfo): Long =
        if (error.loadEventInfo.bytesLoaded > 0) C.TIME_UNSET else super.getRetryDelayMsFor(error)
}
