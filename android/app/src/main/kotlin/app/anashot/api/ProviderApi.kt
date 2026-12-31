package app.anashot.api

import java.io.File

const val PROVIDER_API = 2

interface MatchProvider {
    val id: String
    val version: Int
    fun selfTest()
    fun listMatches(windowUtc: WindowUtc): List<Match>
    fun resolve(eventRef: String): List<Stream>
}

data class WindowUtc(val start: Long, val end: Long)
enum class Status { SCHEDULED, LIVE, BREAK, FINISHED, POSTPONED, UNKNOWN }
data class Team(val name: String, val badgeUrl: String? = null, val goals: Int? = null)
data class Match(
    val eventRef: String,
    val home: Team,
    val away: Team,
    val competition: String? = null,
    val kickoffUtc: Long? = null,
    val endUtc: Long? = null,
    val status: Status = Status.UNKNOWN,
    val minute: Int? = null,
    val fixtureId: String? = null,
    val channel: String? = null,
    val commentary: String? = null,
    val leagueLogoUrl: String? = null,
    val hasStream: Boolean = true
)

enum class Format { HLS, DASH, MP4, AUTO }
data class Stream(
    val url: String,
    val format: Format,
    val quality: String? = null,
    val commentary: String? = null,
    val headers: Map<String, String> = emptyMap(),
    val expiresUtc: Long? = null
) {
    override fun toString() = "Stream($format, $quality, $commentary)"
}

data class Channel(val ref: String, val name: String, val group: String? = null, val logoUrl: String? = null)
interface ChannelProvider : MatchProvider { fun listChannels(): List<Channel> }
interface ChannelsOnly : ChannelProvider
interface ScoresOnly : MatchProvider
interface StatefulProvider : MatchProvider { fun initStorage(directory: File) }
interface ConfigurableFeed : MatchProvider { val configured: Boolean; fun withEndpoint(httpsBase: String): MatchProvider }
