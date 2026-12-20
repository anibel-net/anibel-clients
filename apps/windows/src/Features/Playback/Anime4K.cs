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

internal enum UpscaleMode { Off, Anime4K, Detail, Sharp, Four }

/// <summary>The core assigns texture slots. The player and Win2D share one device.</summary>
internal sealed partial class Anime4K : IDisposable
{
    private sealed record Surface(uint Scale, bool Color);
    private sealed record Pass(int[] Inputs, int Target, string Shader);
    private sealed record Plan(uint MaxWidth, uint MaxHeight, uint Scale, Surface[] Surfaces, Pass[] Passes);
    private sealed record Stage(PixelShaderEffect Effect, int[] Inputs, int Target);

    private readonly CanvasDevice _device = CanvasDevice.GetSharedDevice();
    private readonly Stage[] _stages;
    private readonly Surface[] _surfaces;
    private readonly uint _maxWidth, _maxHeight;
    private readonly List<ScaleEffect> _scalers = [];
    private readonly CanvasRenderTarget?[] _scratch;
    private CanvasRenderTarget? _input;
    private CanvasImageSource? _output;
    internal UpscaleMode Mode { get; }
    internal uint Scale { get; }

    internal static string Key(UpscaleMode mode) => mode switch
    {
        UpscaleMode.Anime4K => "anime4k",
        UpscaleMode.Detail => "detail",
        UpscaleMode.Sharp => "sharp",
        UpscaleMode.Four => "4x",
        _ => throw new ArgumentOutOfRangeException(nameof(mode))
    };

    internal static async Task<Anime4K> LoadAsync(ICoreClient core, UpscaleMode mode, CancellationToken ct)
    {
        var plan = await core.CallAsync<Plan>(CoreCommand.VideoUpscale, new { renderer = "direct2d", mode = Key(mode) }, ct);
        if (plan.Scale is not (2 or 4) || plan.Passes.Length == 0 || plan.Passes[^1].Target != 0)
            throw new InvalidDataException();
        var programs = await Task.Run(() => plan.Passes.Select(pass =>
        {
            ct.ThrowIfCancellationRequested();
            return Compile(pass.Shader);
        }).ToArray(), ct);
        ct.ThrowIfCancellationRequested();
        return new Anime4K(mode, plan, programs);
    }

    private Anime4K(UpscaleMode mode, Plan plan, byte[][] programs)
    {
        Mode = mode;
        Scale = plan.Scale;
        _maxWidth = plan.MaxWidth;
        _maxHeight = plan.MaxHeight;
        _surfaces = plan.Surfaces;
        _scratch = new CanvasRenderTarget?[_surfaces.Length];
        _stages = new Stage[programs.Length];
        try
        {
            for (int i = 0; i < programs.Length; i++)
            {
                var pass = plan.Passes[i];
                var effect = new PixelShaderEffect(programs[i]);
                _stages[i] = new Stage(effect, pass.Inputs, pass.Target);
                effect.BufferPrecision = CanvasBufferPrecision.Precision16Float;
                // Convolutions read one texel either side. At double size
                // the cubic sampler reaches two source texels (four pixels).
                effect.MaxSamplerOffset = Expands(_stages[i]) ? 4 : 1;
                effect.Source1Mapping = SamplerCoordinateMapping.Offset;
                effect.Source1BorderMode = EffectBorderMode.Hard;
                effect.Source1Interpolation = CanvasImageInterpolation.NearestNeighbor;
                if (pass.Inputs.Length > 1)
                {
                    effect.Source2Mapping = SamplerCoordinateMapping.Offset;
                    effect.Source2BorderMode = EffectBorderMode.Hard;
                    effect.Source2Interpolation = CanvasImageInterpolation.NearestNeighbor;
                }
            }
        }
        catch { Dispose(); throw; }
    }

    private bool Expands(Stage stage)
    {
        uint input = stage.Inputs[0] == 0 ? 1 : _surfaces[stage.Inputs[0] - 1].Scale;
        uint output = stage.Target == 0 ? Scale : _surfaces[stage.Target - 1].Scale;
        return output > input;
    }

    internal CanvasRenderTarget Prepare(uint width, uint height)
    {
        if (width == 0 || height == 0 || width > _maxWidth || height > _maxHeight)
            throw new NotSupportedException();
        if (_input?.SizeInPixels.Width == width && _input.SizeInPixels.Height == height) return _input;
        ReleaseFrames();
        for (int i = 0; i < _scratch.Length; i++)
        {
            var slot = _surfaces[i];
            _scratch[i] = new CanvasRenderTarget(_device, checked(width * slot.Scale), checked(height * slot.Scale), 96,
                slot.Color ? DirectXPixelFormat.B8G8R8A8UIntNormalized : DirectXPixelFormat.R16G16B16A16Float,
                slot.Color ? CanvasAlphaMode.Ignore : CanvasAlphaMode.Premultiplied);
        }
        _input = new CanvasRenderTarget(_device, width, height, 96,
            DirectXPixelFormat.B8G8R8A8UIntNormalized, CanvasAlphaMode.Ignore);
        foreach (var stage in _stages)
        {
            var effect = stage.Effect;
            for (int i = 0; i < stage.Inputs.Length; i++)
            {
                int id = stage.Inputs[i];
                ICanvasImage source = id == 0 ? _input : _scratch[id - 1]!;
                if (Expands(stage))
                {
                    var scaled = new ScaleEffect
                    {
                        Source = source, Scale = new Vector2(2), InterpolationMode = CanvasImageInterpolation.NearestNeighbor,
                        BorderMode = EffectBorderMode.Hard, BufferPrecision = CanvasBufferPrecision.Precision16Float
                    };
                    _scalers.Add(scaled);
                    source = scaled;
                }
                switch (i)
                {
                    case 0: effect.Source1 = source; break;
                    case 1: effect.Source2 = source; break;
                    case 2: effect.Source3 = source; effect.Source3Mapping = SamplerCoordinateMapping.OneToOne; break;
                    case 3: effect.Source4 = source; effect.Source4Mapping = SamplerCoordinateMapping.OneToOne; break;
                    case 4: effect.Source5 = source; effect.Source5Mapping = SamplerCoordinateMapping.OneToOne; break;
                    case 5: effect.Source6 = source; effect.Source6Mapping = SamplerCoordinateMapping.OneToOne; break;
                    case 6: effect.Source7 = source; effect.Source7Mapping = SamplerCoordinateMapping.OneToOne; break;
                    default: throw new InvalidDataException();
                }
            }
        }
        return _input;
    }

    internal CanvasImageSource Render(MediaPlayer player)
    {
        var session = player.PlaybackSession;
        var input = Prepare(session.NaturalVideoWidth, session.NaturalVideoHeight);
        player.CopyFrameToVideoSurface(input);
        _output ??= new CanvasImageSource(_device, checked(input.SizeInPixels.Width * Scale), checked(input.SizeInPixels.Height * Scale), 96);
        using var target = _output.CreateDrawingSession(Microsoft.UI.Colors.Black);
        Draw(target);
        return _output;
    }

    internal void Draw(CanvasDrawingSession target)
    {
        // Copy preserves signed features even when alpha is negative.
        foreach (var stage in _stages)
        {
            if (stage.Target == 0)
            {
                var size = _input!.Size;
                target.Blend = CanvasBlend.Copy;
                target.DrawImage(stage.Effect, 0, 0, new Rect(0, 0, size.Width * Scale, size.Height * Scale));
                continue;
            }
            var output = _scratch[stage.Target - 1]!;
            using var drawing = output.CreateDrawingSession();
            drawing.Blend = CanvasBlend.Copy;
            drawing.DrawImage(stage.Effect, 0, 0, new Rect(0, 0, output.Size.Width, output.Size.Height));
        }
    }

    private void ReleaseFrames()
    {
        _output = null;
        foreach (var scaler in _scalers) scaler.Dispose();
        _scalers.Clear();
        _input?.Dispose();
        _input = null;
        foreach (var scratch in _scratch) scratch?.Dispose();
        Array.Clear(_scratch);
    }

    public void Dispose()
    {
        foreach (var stage in _stages) stage?.Effect.Dispose();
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
