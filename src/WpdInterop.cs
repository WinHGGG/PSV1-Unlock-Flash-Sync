// Windows WPD COM ABI, derived from the Windows system type library.
// x86 only. Reserved slots preserve vtable order and must never be called.
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential, Pack = 4)]
public struct Key
{
    public Guid fmtid; public uint pid; public Key(Guid g, uint p)
    {
        fmtid = g;
        pid = p;
    }
}
[StructLayout(LayoutKind.Explicit, Size = 16)]
public struct Prop
{
    [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public uint value;
}
[ComImport, Guid("625E2DF8-6392-4CF0-9AD1-3CFA5F17775C"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IPortableDevice
{
    void Open([In][MarshalAs(UnmanagedType.LPWStr)] string pszPnPDeviceID, [In][MarshalAs(UnmanagedType.Interface)] IPortableDeviceValues pClientInfo);
    void SendCommand([In] uint dwFlags, [In][MarshalAs(UnmanagedType.Interface)] IPortableDeviceValues pParameters, [MarshalAs(UnmanagedType.Interface)] out IPortableDeviceValues ppResults);
    void Reserved2();
    void Reserved3();
    void Cancel();
    void Close();
    void Reserved6();
    void Reserved7();
    void Reserved8();
}
[ComImport, Guid("6848F6F2-3155-4F86-B6F5-263EEEAB3143"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IPortableDeviceValues
{
    void Reserved0();
    void Reserved1();
    void Reserved2();
    void Reserved3();
    void SetStringValue([In] ref Key key, [In][MarshalAs(UnmanagedType.LPWStr)] string Value);
    void GetStringValue([In] ref Key key, [MarshalAs(UnmanagedType.LPWStr)] out string pValue);
    void SetUnsignedIntegerValue([In] ref Key key, [In] uint Value);
    void GetUnsignedIntegerValue([In] ref Key key, out uint pValue);
    void Reserved8();
    void Reserved9();
    void SetUnsignedLargeIntegerValue([In] ref Key key, [In] ulong Value);
    void GetUnsignedLargeIntegerValue([In] ref Key key, out ulong pValue);
    void Reserved12();
    void Reserved13();
    void Reserved14();
    void Reserved15();
    void Reserved16();
    void GetErrorValue([In] ref Key key, [MarshalAs(UnmanagedType.Error)] out int pValue);
    void Reserved18();
    void Reserved19();
    void Reserved20();
    void Reserved21();
    void Reserved22();
    void Reserved23();
    void SetGuidValue([In] ref Key key, [In] ref Guid Value);
    void Reserved25();
    void SetBufferValue([In] ref Key key, [In] ref byte pValue, [In] uint cbValue);
    void GetBufferValue([In] ref Key key, out IntPtr ppValue, out uint pcbValue);
    void Reserved28();
    void Reserved29();
    void SetIPortableDevicePropVariantCollectionValue([In] ref Key key, [In][MarshalAs(UnmanagedType.Interface)] IPortableDevicePropVariantCollection pValue);
    void GetIPortableDevicePropVariantCollectionValue([In] ref Key key, [MarshalAs(UnmanagedType.Interface)] out IPortableDevicePropVariantCollection ppValue);
    void Reserved32();
    void Reserved33();
    void Reserved34();
    void Reserved35();
    void Reserved36();
    void Reserved37();
    void Reserved38();
    void Reserved39();
}
[ComImport, Guid("89B2E422-4F1B-4316-BCEF-A44AFEA83EB3"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IPortableDevicePropVariantCollection
{
    void GetCount([In] ref uint pcElems);
    void GetAt([In] uint dwIndex, [In, Out] ref Prop pValue);
    void Add([In] ref Prop pValue);
    void Reserved3();
    void Reserved4();
    void Reserved5();
    void Reserved6();
}
[ComImport, Guid("A1567595-4C2F-4574-A6FA-ECEF917B9A40"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IPortableDeviceManager
{
    void GetDevices([In, Out, MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr, SizeParamIndex = 1)] string[] ids, ref uint count);
    void RefreshDeviceList();
    void Reserved2();
    void Reserved3();
    void Reserved4();
    void Reserved5();
    void Reserved6();
}
