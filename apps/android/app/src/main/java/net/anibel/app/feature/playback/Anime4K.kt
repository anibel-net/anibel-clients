package net.anibel.app

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import androidx.media3.effect.PassthroughShaderProgram

internal enum class UpscaleMode(val id: String, val label: Int) {
    Off("off", R.string.player_off), Standard("anime4k", R.string.player_upscale_standard),
    Detail("detail", R.string.player_upscale_detail), Sharp("sharp", R.string.player_upscale_sharp),
    Four("4x", R.string.player_upscale_four)
}

/** Media3 owns the GL thread and the input and output frames. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class Anime4K private constructor(
    private val vertex: String,
    val mode: UpscaleMode,
    val scale: Int,
    private val passes: List<Pass>,
    private val surfaces: List<Surface>,
    private val maxWidth: Int,
    private val maxHeight: Int,
    private val available: (Anime4K, Boolean) -> Unit
) : GlEffect {
    private class Surface(val scale: Int, val color: Boolean)
    private class Pass(val shader: String, val inputs: IntArray, val target: Int)

    companion object {
        suspend fun load(core: CoreClient, mode: UpscaleMode, available: (Anime4K, Boolean) -> Unit): Anime4K {
            val plan = core.call(CoreCommand.VideoUpscale, json("renderer" to "gles", "mode" to mode.id))
            val scale = plan.getInt("scale")
            require(scale == 2 || scale == 4)
            val scratch = plan.getJSONArray("surfaces")
            val surfaces = List(scratch.length()) {
                val slot = scratch.getJSONObject(it)
                Surface(slot.getInt("scale").also { size -> require(size in 1..scale) }, slot.getBoolean("color"))
            }
            val shaders = plan.getJSONArray("passes")
            val passes = List(shaders.length()) {
                val pass = shaders.getJSONObject(it)
                val inputs = pass.getJSONArray("inputs")
                Pass(pass.getString("shader"), IntArray(inputs.length()) { slot -> inputs.getInt(slot) }, pass.getInt("target"))
            }
            return Anime4K(plan.getString("vertex"), mode, scale, passes, surfaces,
                plan.getInt("maxWidth"), plan.getInt("maxHeight"), available)
        }
    }

    fun accepts(width: Int, height: Int) = width in 1..maxWidth && height in 1..maxHeight

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram {
        if (!useHdr && GlUtil.getContextMajorVersion() >= 3) {
            val program = Program()
            try {
                program.compile()
                return program
            } catch (_: GlUtil.GlException) {
                program.release()
            }
        }
        available(this, false)
        return PassthroughShaderProgram()
    }

    private inner class Program : BaseGlShaderProgram(false, 1) {
        private val shaders = mutableListOf<GlProgram>()
        private val textures = IntArray(surfaces.size)
        private val targets = IntArray(surfaces.size)
        private val samplers = Array(passes.maxOf { it.inputs.size }) { "image$it" }
        private val bound = IntArray(1)
        private var width = 0
        private var height = 0
        private var firstFrame = true

        fun compile() {
            for (pass in passes) shaders.add(GlProgram(vertex, pass.shader))
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, bound, 0)
            if (!accepts(inputWidth, inputHeight) || maxOf(inputWidth, inputHeight) > bound[0] / scale)
                throw VideoFrameProcessingException("Unsupported Anime4K input size")
            clearScratch()
            width = inputWidth
            height = inputHeight
            for (i in textures.indices) {
                val slot = surfaces[i]
                textures[i] = GlUtil.createTexture(width * slot.scale, height * slot.scale, !slot.color)
                targets[i] = GlUtil.createFboForTexture(textures[i])
                if (GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER) != GLES20.GL_FRAMEBUFFER_COMPLETE)
                    throw VideoFrameProcessingException("No RGBA16F render target")
            }
            return Size(width * scale, height * scale)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, bound, 0)
            for (i in shaders.indices) {
                val pass = passes[i]
                val shader = shaders[i]
                val target = pass.target - 1
                if (target < 0) GlUtil.focusFramebufferUsingCurrentContext(bound[0], width * scale, height * scale)
                else {
                    val size = surfaces[target].scale
                    GlUtil.focusFramebufferUsingCurrentContext(targets[target], width * size, height * size)
                }
                shader.use()
                for (unit in pass.inputs.indices) {
                    val slot = pass.inputs[unit]
                    shader.setSamplerTexIdUniform(samplers[unit], if (slot == 0) inputTexId else textures[slot - 1], unit)
                }
                shader.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
                GlUtil.checkGlError()
            }
            if (firstFrame) {
                firstFrame = false
                available(this@Anime4K, true)
            }
        }

        private fun clearScratch() {
            GLES20.glDeleteFramebuffers(targets.size, targets, 0)
            GLES20.glDeleteTextures(textures.size, textures, 0)
            targets.fill(0)
            textures.fill(0)
        }

        override fun release() {
            try {
                clearScratch()
                shaders.forEach { it.delete() }
                shaders.clear()
            } finally { super.release() }
        }
    }
}
