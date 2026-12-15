using System.Runtime.InteropServices;
using PastePlus.Core.Diagnostics;
using PastePlus.Core.Presentation;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Direct3D;
using Windows.Win32.Graphics.Direct3D11;
using Windows.Win32.Graphics.Dxgi;
using Windows.Win32.Graphics.Dxgi.Common;
using Windows.Win32.System.Com;

namespace PastePlus.Native.Capture;

/// <summary>
/// HDR 显示器的单帧 scRGB（RGBA16F）抓取器：通过 D3D11 + <c>IDXGIOutput5.DuplicateOutput1</c> 获取未裁切的高动态范围桌面纹理，
/// 经 <see cref="HdrToneMapper.ConvertCapturedFrameToBgra8"/> 转为标准 sRGB BGRA8（只在真有 HDR 高光时压缩）；
/// 任何不可用情形（跨屏、旋转、UAC、RDP、驱动不支持或超时）返回 null 由 GDI 接管。
/// </summary>
internal static unsafe class HdrScreenCapture
{
    private const uint DxgiModeRotationIdentity = 1;

    public static byte[]? TryCapture(int x, int y, int width, int height, DisplayColorInfo colorInfo)
    {
        if (!colorInfo.IsHdrEnabled || width <= 0 || height <= 0)
            return null;

        IDXGIFactory1* factory = null;
        try
        {
            var factoryId = typeof(IDXGIFactory1).GUID;
            PInvoke.CreateDXGIFactory1(&factoryId, (void**)&factory).ThrowOnFailure();

            for (uint adapterIndex = 0; ; adapterIndex++)
            {
                IDXGIAdapter1* adapter = null;
                if (factory->EnumAdapters1(adapterIndex, &adapter).Failed)
                    return null;

                try
                {
                    for (uint outputIndex = 0; ; outputIndex++)
                    {
                        IDXGIOutput* output = null;
                        if (adapter->EnumOutputs(outputIndex, &output).Failed)
                            break;

                        try
                        {
                            var desc = output->GetDesc();
                            var bounds = desc.DesktopCoordinates;
                            if (desc.AttachedToDesktop == 0
                                || x < bounds.left
                                || y < bounds.top
                                || (long)x + width > bounds.right
                                || (long)y + height > bounds.bottom)
                            {
                                continue;
                            }

                            if ((uint)desc.Rotation is not (0 or DxgiModeRotationIdentity))
                            {
                                Log.Info("HDR 选区位于旋转显示器上，回落 GDI 抓帧");
                                return null;
                            }

                            var box = new D3D11_BOX
                            {
                                left = (uint)(x - bounds.left),
                                top = (uint)(y - bounds.top),
                                front = 0,
                                right = (uint)(x - bounds.left + width),
                                bottom = (uint)(y - bounds.top + height),
                                back = 1,
                            };
                            return CaptureFromOutput(adapter, output, box, width, height, colorInfo.SdrWhiteLevelNits);
                        }
                        finally
                        {
                            Release(ref output);
                        }
                    }
                }
                finally
                {
                    Release(ref adapter);
                }
            }
        }
        catch (Exception error)
        {
            Log.Warn($"HDR 桌面复制抓帧失败，回落 GDI：{error.Message}");
            return null;
        }
        finally
        {
            Release(ref factory);
        }
    }

    private static byte[]? CaptureFromOutput(
        IDXGIAdapter1* adapter,
        IDXGIOutput* output,
        D3D11_BOX box,
        int width,
        int height,
        double sdrWhiteLevelNits)
    {
        IDXGIOutput5* output5 = null;
        ID3D11Device* device = null;
        ID3D11DeviceContext* context = null;
        IDXGIOutputDuplication* duplication = null;
        ID3D11Texture2D* staging = null;

        try
        {
            var output5Id = typeof(IDXGIOutput5).GUID;
            if (output->QueryInterface(&output5Id, (void**)&output5).Failed)
                return null;

            D3D_FEATURE_LEVEL level;
            PInvoke.D3D11CreateDevice(
                (IDXGIAdapter*)adapter,
                D3D_DRIVER_TYPE.D3D_DRIVER_TYPE_UNKNOWN,
                HMODULE.Null,
                D3D11_CREATE_DEVICE_FLAG.D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                null,
                0,
                PInvoke.D3D11_SDK_VERSION,
                &device,
                &level,
                &context).ThrowOnFailure();

            var supportedFormat = DXGI_FORMAT.DXGI_FORMAT_R16G16B16A16_FLOAT;
            output5->DuplicateOutput1((IUnknown*)device, 0, 1, &supportedFormat, &duplication);

            var stagingDesc = new D3D11_TEXTURE2D_DESC
            {
                Width = (uint)width,
                Height = (uint)height,
                MipLevels = 1,
                ArraySize = 1,
                Format = DXGI_FORMAT.DXGI_FORMAT_R16G16B16A16_FLOAT,
                SampleDesc = new DXGI_SAMPLE_DESC { Count = 1 },
                Usage = D3D11_USAGE.D3D11_USAGE_STAGING,
                CPUAccessFlags = D3D11_CPU_ACCESS_FLAG.D3D11_CPU_ACCESS_READ,
            };
            device->CreateTexture2D(&stagingDesc, null, &staging);

            // 新建桌面复制后可能前 1~2 次尚无已合成桌面帧，短暂等待重试。
            uint[] timeoutsMs = [100, 150, 150];
            for (var attempt = 0; attempt < timeoutsMs.Length; attempt++)
            {
                DXGI_OUTDUPL_FRAME_INFO frameInfo;
                IDXGIResource* resource = null;
                var acquireResult = duplication->AcquireNextFrame(timeoutsMs[attempt], &frameInfo, &resource);
                if (acquireResult == HRESULT.DXGI_ERROR_WAIT_TIMEOUT)
                    continue;
                if (acquireResult == HRESULT.DXGI_ERROR_ACCESS_LOST || acquireResult.Failed)
                    return null;

                var copied = false;
                ID3D11Texture2D* texture = null;
                try
                {
                    if (frameInfo.LastPresentTime != 0 || frameInfo.AccumulatedFrames != 0)
                    {
                        var textureId = typeof(ID3D11Texture2D).GUID;
                        resource->QueryInterface(&textureId, (void**)&texture).ThrowOnFailure();

                        D3D11_TEXTURE2D_DESC sourceDesc;
                        texture->GetDesc(&sourceDesc);
                        if (sourceDesc.Format != DXGI_FORMAT.DXGI_FORMAT_R16G16B16A16_FLOAT
                            || sourceDesc.Width < box.right
                            || sourceDesc.Height < box.bottom)
                        {
                            return null;
                        }

                        context->CopySubresourceRegion((ID3D11Resource*)staging, 0, 0, 0, 0, (ID3D11Resource*)texture, 0, &box);
                        copied = true;
                    }
                }
                finally
                {
                    Release(ref texture);
                    Release(ref resource);
                    duplication->ReleaseFrame();
                }

                if (!copied)
                    continue;

                D3D11_MAPPED_SUBRESOURCE mapped;
                context->Map((ID3D11Resource*)staging, 0, D3D11_MAP.D3D11_MAP_READ, 0, &mapped);
                try
                {
                    var minSourceStride = checked(width * 8);
                    if (mapped.pData is null || mapped.RowPitch < (uint)minSourceStride)
                        return null;

                    var sourceStride = checked((int)mapped.RowPitch);
                    var requiredSourceBytes = checked((height - 1) * sourceStride + minSourceStride);
                    var sourceSpan = new ReadOnlySpan<byte>(mapped.pData, requiredSourceBytes);
                    var bgra = new byte[checked(width * height * 4)];
                    // 开着 Windows HDR 不代表画面里有 HDR 内容：没有足够高光时不压缩，SDR 白保持 255。
                    var conversion = HdrToneMapper.ConvertCapturedFrameToBgra8(
                        sourceSpan,
                        sourceStride,
                        bgra,
                        checked(width * 4),
                        width,
                        height,
                        sdrWhiteLevelNits);
                    Log.Info($"HDR 抓帧 {width}x{height} SDR 白 {sdrWhiteLevelNits:0} nits，高光像素 {conversion.HighlightPixels}，{(conversion.ToneMapped ? "压缩高光" : "按 SDR 原样还原")}");
                    return bgra;
                }
                finally
                {
                    context->Unmap((ID3D11Resource*)staging, 0);
                }
            }

            return null;
        }
        finally
        {
            Release(ref staging);
            Release(ref duplication);
            Release(ref context);
            Release(ref device);
            Release(ref output5);
        }
    }

    private static void Release<T>(ref T* pointer) where T : unmanaged
    {
        if (pointer is null) return;
        ((IUnknown*)pointer)->Release();
        pointer = null;
    }
}
