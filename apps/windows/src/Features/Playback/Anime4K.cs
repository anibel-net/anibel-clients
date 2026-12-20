using System.Numerics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;
using System.Text;
using Anibel.App.Core;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.UI.Xaml;
using Windows.Foundation;
using Windows.Graphics.DirectX;
using Windows.Media.Playback;

namespace Anibel.App.Playback;

/// <summary>Five Direct2D passes. The player, intermediate surfaces and XAML output share one device.</summary>
internal sealed partial class Anime4K : IDisposable
{
    private sealed record Plan(uint MaxWidth, uint MaxHeight, string[] Passes);

    private readonly CanvasDevice _device = CanvasDevice.GetSharedDevice();
    private readonly PixelShaderEffect[] _passes = new PixelShaderEffect[5];
    private readonly uint _maxWidth, _maxHeight;
    private readonly ScaleEffect _residual = Scale(CanvasImageInterpolation.NearestNeighbor);
    private readonly ScaleEffect _base = Scale(CanvasImageInterpolation.Linear);
    private readonly CanvasRenderTarget?[] _scratch = new CanvasRenderTarget?[2];
    private CanvasRenderTarget? _input;
    private CanvasImageSource? _output;

    internal static async Task<Anime4K> LoadAsync(ICoreClient core, CancellationToken ct)
    {
        var plan = await core.CallAsync<Plan>(CoreCommand.VideoUpscale, new { renderer = "direct2d" }, ct);
        if (plan.Passes.Length != 5) throw new InvalidDataException();
        var programs = await Task.Run(() => plan.Passes.Select(pass =>
        {
            ct.ThrowIfCancellationRequested();
            return Compile(pass);
        }).ToArray(), ct);
        ct.ThrowIfCancellationRequested();
        return new Anime4K(plan, programs);
    }

    private Anime4K(Plan plan, byte[][] programs)
    {
        _maxWidth = plan.MaxWidth;
        _maxHeight = plan.MaxHeight;
        try
        {
            for (int i = 0; i < programs.Length; i++)
            {
                var effect = _passes[i] = new PixelShaderEffect(programs[i]);
                if (i == programs.Length - 1)
                {
                    effect.Source1 = _residual;
                    effect.Source2 = _base;
                    effect.Source1Mapping = effect.Source2Mapping = SamplerCoordinateMapping.OneToOne;
                }
                else
                {
                    effect.Source1Mapping = SamplerCoordinateMapping.Offset;
                    effect.MaxSamplerOffset = 1;
                    effect.Source1BorderMode = EffectBorderMode.Hard;
                    effect.Source1Interpolation = CanvasImageInterpolation.NearestNeighbor;
                    effect.BufferPrecision = CanvasBufferPrecision.Precision16Float;
                }
            }
        }
        catch { Dispose(); throw; }
    }

    private static ScaleEffect Scale(CanvasImageInterpolation interpolation) => new()
    {
        Scale = new Vector2(2), InterpolationMode = interpolation,
        BorderMode = EffectBorderMode.Hard, BufferPrecision = CanvasBufferPrecision.Precision16Float
    };

    internal CanvasRenderTarget Prepare(uint width, uint height)
    {
        if (width == 0 || height == 0 || width > _maxWidth || height > _maxHeight)
            throw new NotSupportedException();
        if (_input?.SizeInPixels.Width == width && _input.SizeInPixels.Height == height) return _input;
        ReleaseFrames();
        for (int i = 0; i < _scratch.Length; i++)
            _scratch[i] = new CanvasRenderTarget(_device, width, height, 96,
                DirectXPixelFormat.R16G16B16A16Float, CanvasAlphaMode.Premultiplied);
        _input = new CanvasRenderTarget(_device, width, height, 96,
            DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
        _base.Source = _input;
        _residual.Source = _scratch[1];
        for (int i = 0; i < _passes.Length - 1; i++)
            _passes[i].Source1 = i == 0 ? _input : _scratch[(i - 1) % 2];
        return _input;
    }

    internal CanvasImageSource Render(MediaPlayer player)
    {
        var session = player.PlaybackSession;
        var input = Prepare(session.NaturalVideoWidth, session.NaturalVideoHeight);
        player.CopyFrameToVideoSurface(input);
        _output ??= new CanvasImageSource(_device, input.SizeInPixels.Width * 2, input.SizeInPixels.Height * 2, 96);
        using var target = _output.CreateDrawingSession(Microsoft.UI.Colors.Black);
        Draw(target);
        return _output;
    }

    internal void Draw(CanvasDrawingSession target)
    {
        // Copy preserves signed convolution data even when its fourth channel
        // is negative. Only the final pass writes ordinary opaque colors.
        var size = _input!.Size;
        var bounds = new Rect(0, 0, size.Width, size.Height);
        for (int i = 0; i < _passes.Length - 1; i++)
        {
            using var pass = _scratch[i % 2]!.CreateDrawingSession();
            pass.Blend = CanvasBlend.Copy;
            pass.DrawImage(_passes[i], 0, 0, bounds);
        }
        target.Blend = CanvasBlend.Copy;
        target.DrawImage(_passes[^1], 0, 0, new Rect(0, 0, size.Width * 2, size.Height * 2));
    }

    private void ReleaseFrames()
    {
        _output = null;
        _input?.Dispose();
        _input = null;
        foreach (var scratch in _scratch) scratch?.Dispose();
        Array.Clear(_scratch);
    }

    public void Dispose()
    {
        foreach (var effect in _passes) effect?.Dispose();
        _residual.Dispose();
        _base.Dispose();
        ReleaseFrames();
    }

    // The only input is HLSL built from weights bundled in the local core.
    // Compile the COM wrapper with the app so it also works in trimmed releases.
    [GeneratedComInterface(Options = ComInterfaceOptions.ComObjectWrapper)]
    [Guid("8BA5FB08-5195-40E2-AC58-0D989C3A0102")]
    internal partial interface ID3DBlob
    {
        [PreserveSig] IntPtr GetBufferPointer();
        [PreserveSig] nuint GetBufferSize();
    }

    [LibraryImport("d3dcompiler_47.dll", StringMarshalling = StringMarshalling.Utf8)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial int D3DCompile(ReadOnlySpan<byte> data, nuint length, IntPtr name, IntPtr defines,
        IntPtr include, string entry, string target, uint options, uint flags,
        [MarshalUsing(typeof(UniqueComInterfaceMarshaller<ID3DBlob>))] out ID3DBlob? code,
        [MarshalUsing(typeof(UniqueComInterfaceMarshaller<ID3DBlob>))] out ID3DBlob? errors);

    private static byte[] Compile(string pass)
    {
        var data = Encoding.UTF8.GetBytes(pass);
        int result = D3DCompile(data, (nuint)data.Length, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero,
            "main", "ps_4_0", 0, 0, out var code, out var errors);
        try
        {
            if (result < 0 && errors is not null)
                throw new COMException(Marshal.PtrToStringUTF8(errors.GetBufferPointer(), checked((int)errors.GetBufferSize())).TrimEnd('\0'), result);
            Marshal.ThrowExceptionForHR(result);
            var bytes = new byte[checked((int)code!.GetBufferSize())];
            Marshal.Copy(code.GetBufferPointer(), bytes, 0, bytes.Length);
            return bytes;
        }
        finally
        {
            static void Release(object? blob) => (blob as ComObject)?.FinalRelease();
            Release(code);
            Release(errors);
        }
    }
}
