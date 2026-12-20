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

/** Media3 owns the GL thread and the input and output frames. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class Anime4K private constructor(
    private val vertex: String,
    private val passes: List<String>,
    private val maxWidth: Int,
    private val maxHeight: Int,
    private val available: (Anime4K, Boolean) -> Unit
) : GlEffect {
    companion object {
        suspend fun load(core: CoreClient, available: (Anime4K, Boolean) -> Unit): Anime4K {
            val plan = core.call(CoreCommand.VideoUpscale, json("renderer" to "gles"))
            val passes = plan.getJSONArray("passes")
            require(passes.length() == 5)
            return Anime4K(plan.getString("vertex"), List(passes.length()) { passes.getString(it) },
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
        private val textures = IntArray(2)
        private val targets = IntArray(2)
        private val bound = IntArray(1)
        private var width = 0
        private var height = 0
        private var firstFrame = true

        fun compile() {
            for (fragment in passes) shaders.add(GlProgram(vertex, fragment))
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, bound, 0)
            if (!accepts(inputWidth, inputHeight) || maxOf(inputWidth, inputHeight) > bound[0] / 2)
                throw VideoFrameProcessingException("Unsupported Anime4K input size")
            clearScratch()
            width = inputWidth
            height = inputHeight
            for (i in textures.indices) {
                textures[i] = GlUtil.createTexture(width, height, true)
                targets[i] = GlUtil.createFboForTexture(textures[i])
                if (GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER) != GLES20.GL_FRAMEBUFFER_COMPLETE)
                    throw VideoFrameProcessingException("No RGBA16F render target")
            }
            return Size(width * 2, height * 2)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, bound, 0)
            var input = inputTexId
            for (i in shaders.indices) {
                val last = i == shaders.lastIndex
                val shader = shaders[i]
                if (last) GlUtil.focusFramebufferUsingCurrentContext(bound[0], width * 2, height * 2)
                else GlUtil.focusFramebufferUsingCurrentContext(targets[i % 2], width, height)
                shader.use()
                shader.setSamplerTexIdUniform("image", input, 0)
                if (last) shader.setSamplerTexIdUniform("original", inputTexId, 1)
                shader.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLES, 0, 3)
                GlUtil.checkGlError()
                input = textures[i % 2]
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
