package net.anibel.app

import android.opengl.EGL14
import android.opengl.GLES20
import android.widget.Button
import androidx.activity.compose.setContent
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performScrollTo
import androidx.test.espresso.Espresso.onView
import androidx.test.espresso.action.ViewActions.click
import androidx.test.espresso.matcher.RootMatchers.isDialog
import androidx.test.espresso.matcher.ViewMatchers.withText
import androidx.compose.ui.test.performClick
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.PassthroughShaderProgram
import androidx.media3.ui.PlayerView
import java.nio.ByteBuffer
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.Assert.*
import java.io.File
import java.security.MessageDigest

/** Real decoder/frame and close checks using generated media and isolated core storage. */
@androidx.annotation.OptIn(UnstableApi::class)
class LocalPlaybackTest {
    @get:Rule val compose = createAndroidComposeRule<MobileActivity>()
    @Test fun localVideoRendersSeeksAndCloses() = checkVideo(isTv = false)
    @Test fun tvVideoRendersSeeksAndCloses() = checkVideo(isTv = true)

    private fun checkVideo(isTv: Boolean) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val folder = File(compose.activity.cacheDir, "local-playback-${java.util.UUID.randomUUID()}").apply { mkdirs() }
        val id = "fixture"
        val hash = MessageDigest.getInstance("SHA-256").digest(id.toByteArray()).joinToString("") { "%02x".format(it) }
        val relative = "downloads/$hash/video.mp4"
        File(folder, relative).apply {
            parentFile!!.mkdirs()
            instrumentation.context.assets.open("video.mp4").use { input -> outputStream().use { input.copyTo(it) } }
        }
        File(folder, "downloads.json").writeText(org.json.JSONArray().put(json("id" to id, "kind" to "video",
            "request" to json("episodeId" to "fixture-episode", "episodeUrl" to "https://example.invalid/video", "title" to "Fixture"),
            "status" to "completed", "assets" to json("videoPath" to relative), "bytes" to 0, "parts_done" to 1,
            "parts_total" to 1, "created" to 0)).toString())
        val core = CoreClient(folder)
        try {
            compose.activityRule.scenario.onActivity { activity ->
                activity.setContent {
                    CompositionLocalProvider(LocalCore provides core) {
                        PlayerScreen(json("downloadId" to id), isTv)
                    }
                }
            }
            compose.waitUntil(30_000) { compose.onAllNodesWithTag("player_ready").fetchSemanticsNodes().isNotEmpty() || compose.onAllNodesWithTag("player_error").fetchSemanticsNodes().isNotEmpty() }
            compose.onNodeWithTag("player_ready").assertIsDisplayed()
            lateinit var player: androidx.media3.common.Player
            compose.runOnIdle {
                player = compose.activity.findViewById<androidx.media3.ui.PlayerView>(R.id.native_player).player!!
                assertTrue(player.duration > 0)
                assertTrue(player.currentTracks.groups.any { it.type == androidx.media3.common.C.TRACK_TYPE_AUDIO })
                player.pause(); player.seekTo(2000)
            }
            compose.waitUntil(10_000) {
                var ready = false
                instrumentation.runOnMainSync { ready = player.playbackState == androidx.media3.common.Player.STATE_READY && kotlin.math.abs(player.currentPosition - 2000) < 500 }
                ready
            }
            fun controls() {
                compose.runOnIdle { compose.activity.findViewById<PlayerView>(R.id.native_player).showController() }
            }
            fun choose(current: UpscaleMode, mode: UpscaleMode) {
                controls()
                if (isTv) {
                    compose.runOnIdle {
                        val button = compose.activity.findViewById<Button>(R.id.player_upscale)
                        assertEquals(ui(if (current == UpscaleMode.Off) R.string.player_upscale else current.label), button.text.toString())
                        assertTrue(button.isEnabled && button.performClick())
                    }
                    onView(withText(ui(mode.label))).inRoot(isDialog()).perform(click())
                } else {
                    compose.onNodeWithTag("player_settings").performClick()
                    compose.onNodeWithTag("player_upscale").performClick()
                    compose.onNodeWithText(ui(current.label)).assertIsSelected()
                    compose.onNodeWithText(ui(mode.label)).performScrollTo().performClick()
                }
            }
            choose(UpscaleMode.Off, UpscaleMode.Standard)
            compose.waitForIdle()
            compose.waitUntil(15_000) {
                var ready = false
                instrumentation.runOnMainSync { ready = player.playbackState == androidx.media3.common.Player.STATE_READY }
                ready && compose.onAllNodesWithTag("player_ready").fetchSemanticsNodes().isNotEmpty()
            }
            choose(UpscaleMode.Standard, UpscaleMode.Off)
            compose.runOnIdle {
                assertSame(player, compose.activity.findViewById<PlayerView>(R.id.native_player).player)
                assertFalse(player.playWhenReady)
                assertTrue(kotlin.math.abs(player.currentPosition - 2000) < 500)
                player.play()
            }
            compose.waitUntil(10_000) {
                var advanced = false
                instrumentation.runOnMainSync { advanced = player.currentPosition > 2400 && player.playerError == null }
                advanced
            }
        } finally {
            compose.activityRule.scenario.onActivity { it.setContent {} }
            compose.waitForIdle()
            runBlocking { core.close() }
            folder.deleteRecursively()
        }
    }

    @Test fun shaderMatchesReferencePixels() {
        val folder = File(compose.activity.cacheDir, "filter-${java.util.UUID.randomUUID()}").apply { mkdirs() }
        val core = CoreClient(folder)
        val effects = try {
            runBlocking {
                UpscaleMode.entries.filter { it != UpscaleMode.Off }.map { mode ->
                    Anime4K.load(core, mode) { _, _ -> }
                }
            }
        } finally {
            runBlocking { core.close() }
            folder.deleteRecursively()
        }
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val fixture = org.json.JSONObject(assets.open("anime4k.json").bufferedReader().use { it.readText() })
        val display = GlUtil.getDefaultEglDisplay()
        val context = GlUtil.createEglContext(EGL14.EGL_NO_CONTEXT, display, 3, GlUtil.EGL_CONFIG_ATTRIBUTES_RGBA_8888)
        val surface = GlUtil.createFocusedPlaceholderEglSurface(context, display)
        try {
            for (effect in effects) checkPixels(effect, fixture)
        } finally {
            GlUtil.destroyEglSurface(display, surface)
            GlUtil.destroyEglContext(display, context)
            GlUtil.terminate(display)
        }
    }

    private fun checkPixels(effect: Anime4K, fixture: org.json.JSONObject) {
        assertTrue(effect.accepts(1920, 1080))
        assertFalse(effect.accepts(0, 1))
        assertFalse(effect.accepts(Int.MAX_VALUE, 1))
        assertTrue(effect.toGlShaderProgram(compose.activity, true) is PassthroughShaderProgram)
        val scale = if (effect.mode == UpscaleMode.Four) 4 else 2
        val width = 3 * scale
        val height = 2 * scale
        val expected = fixture.getJSONObject("modes").getJSONArray(effect.mode.id)
        val program = effect.toGlShaderProgram(compose.activity, false) as BaseGlShaderProgram
        val input = GlUtil.createTexture(3, 2, false)
        val output = GlUtil.createTexture(width, height, false)
        val target = GlUtil.createFboForTexture(output)
        try {
            // Media3 textures start at the bottom left. The shared fixture starts at the top.
            val source = ByteBuffer.allocateDirect(24)
            for (row in 1 downTo 0) for (x in 0..2) {
                val p = fixture.getJSONArray("input").getJSONArray(row * 3 + x)
                for (c in 0..2) source.put(p.getInt(c).toByte())
                source.put(255.toByte())
            }
            source.rewind()
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, input)
            GLES20.glTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, 3, 2, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, source)
            val size = program.configure(3, 2)
            assertEquals(width, size.width)
            assertEquals(height, size.height)
            GlUtil.focusFramebufferUsingCurrentContext(target, width, height)
            program.drawFrame(input, 0)
            val result = ByteBuffer.allocateDirect(width * height * 4)
            GLES20.glReadPixels(0, 0, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, result)
            GlUtil.checkGlError()
            for (i in 0 until width * height) {
                val offset = ((height - 1 - i / width) * width + i % width) * 4
                val rgb = expected.getJSONArray(i)
                for (c in 0..2) {
                    val sample = result.get(offset + c).toInt() and 255
                    assertTrue("${effect.mode} pixel $i channel $c was $sample", kotlin.math.abs(sample - rgb.getInt(c)) <= 2)
                }
                assertEquals(255, result.get(offset + 3).toInt() and 255)
            }
        } finally {
            program.release()
            GlUtil.deleteFbo(target)
            GlUtil.deleteTexture(output)
            GlUtil.deleteTexture(input)
        }
    }
}
