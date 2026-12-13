using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

class WpdPtp : IDisposable
{
    static readonly Guid Common = new Guid("F0422A9C-5DC8-4440-B5BD-5DF28835658A"),
        Mtp = new Guid("4D545058-1A2E-4106-A357-771E0819FC56"),
        Client = new Guid("204D9F0C-2292-4080-9F42-40664E70F859");
    readonly MtpTransfer transfer;

    static T Create<T>(string id)
    {
        return (T)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid(id)));
    }
    static IPortableDeviceValues Values()
    {
        return Create<IPortableDeviceValues>("0C15D503-D017-47CE-9016-7B3F978721CC");
    }
    static void Log(Action<string> diagnostic, string message)
    {
        if (diagnostic != null) try { diagnostic(message); } catch (Exception) { }
    }
    static void Release(object value, Action<string> diagnostic = null)
    {
        try
        {
            if (value != null && Marshal.IsComObject(value)) Marshal.ReleaseComObject(value);
        }
        catch (Exception error) { Log(diagnostic, "COM_RELEASE_ERROR " + error.Message); }
    }
    static void U(IPortableDeviceValues v, Guid g, uint id, uint n)
    {
        Key k = new Key(g, id);
        v.SetUnsignedIntegerValue(ref k, n);
    }
    static uint U(IPortableDeviceValues v, uint id)
    {
        Key k = new Key(Mtp, id);
        uint n;
        v.GetUnsignedIntegerValue(ref k, out n);
        return n;
    }
    static void S(IPortableDeviceValues v, Guid g, uint id, string s)
    {
        Key k = new Key(g, id);
        v.SetStringValue(ref k, s);
    }
    static string S(IPortableDeviceValues v, uint id)
    {
        Key k = new Key(Mtp, id);
        string s;
        v.GetStringValue(ref k, out s);
        return s;
    }
    static IPortableDeviceValues Command(uint id, Action<string> diagnostic)
    {
        var v = Values();
        try
        {
            Key k = new Key(Common, 1001);
            Guid g = Mtp;
            v.SetGuidValue(ref k, ref g);
            U(v, Common, 1002, id);
            return v;
        }
        catch { Release(v, diagnostic); throw; }
    }
    public static string[] Enumerate()
    {
        var m = Create<IPortableDeviceManager>("0AF10CEC-2ECD-4B92-9581-34F6AE0637F3");
        try
        {
            m.RefreshDeviceList();
            uint n = 0;
            m.GetDevices(null, ref n);
            if (n > 128) throw new IOException("Too many WPD devices");
            var ids = new string[n];
            m.GetDevices(ids, ref n);
            if (n > ids.Length) throw new IOException("WPD device list grew beyond allocation");
            return ids.Take((int)n).ToArray();
        }
        finally { Release(m); }
    }
    public WpdPtp(string id, Action<string> diagnostic = null)
        : this(new ComTransport(id, diagnostic), diagnostic) { }
    // Offline tests inject a fake transport: no enumeration, COM activation, or USB.
    internal WpdPtp(IMtpTransport transport, Action<string> diagnostic = null)
    {
        transfer = new MtpTransfer(transport, diagnostic);
    }
    public sealed class Reply
    {
        public uint Code;
        public uint[] Parameters = new uint[0];
        public byte[] Data = new byte[0];
    }
    public Reply Execute(ushort opcode, uint[] parameters, byte[] outgoing, bool read,
        int? expectedReadLength = null, int maxReadLength = 65536)
    {
        return transfer.Execute(opcode, parameters, outgoing, read, expectedReadLength, maxReadLength);
    }
    public void Dispose() { transfer.Dispose(); }

    sealed class ComTransport : IMtpTransport
    {
        IPortableDevice device;
        readonly Action<string> diagnostic;
        [DllImport("ole32.dll")]
        static extern int PropVariantClear(ref Prop value);

        public ComTransport(string id, Action<string> diagnostic)
        {
            this.diagnostic = diagnostic;
            IPortableDeviceValues v = null;
            try
            {
                device = Create<IPortableDevice>("728A21C5-3D9E-48D7-9810-864848F0F404");
                v = Values();
                S(v, Client, 2, "PowerShot V1 BootDisk");
                U(v, Client, 3, 1);
                U(v, Client, 4, 0);
                U(v, Client, 5, 0);
                U(v, Client, 9, 0xC0000000);
                U(v, Client, 10, 3);
                device.Open(id, v);
            }
            catch
            {
                try { Close(); }
                catch (Exception error) { Log(diagnostic, "OPEN_CLEANUP_ERROR " + error.Message); }
                throw;
            }
            finally { Release(v, diagnostic); }
        }

        // Caller owns request; this method owns response only until a successful return.
        IPortableDeviceValues Send(IPortableDeviceValues request)
        {
            if (device == null) throw new ObjectDisposedException("ComTransport");
            IPortableDeviceValues response = null;
            try
            {
                device.SendCommand(0, request, out response);
                if (response == null) throw new IOException("Missing WPD command response");
                Key k = new Key(Common, 1003);
                int hr;
                response.GetErrorValue(ref k, out hr);
                Marshal.ThrowExceptionForHR(hr);
                return response;
            }
            catch { Release(response, diagnostic); throw; }
        }

        Reply Response(IPortableDeviceValues v)
        {
            var r = new Reply();
            r.Code = U(v, 1003);
            Key k = new Key(Mtp, 1004);
            IPortableDevicePropVariantCollection c = null;
            try
            {
                // WPD documents response parameters as optional.
                try { v.GetIPortableDevicePropVariantCollectionValue(ref k, out c); }
                catch (COMException error)
                {
                    if (error.ErrorCode == unchecked((int)0x80070490)) return r; // ERROR_NOT_FOUND
                    throw;
                }
                if (c == null) return r;
                uint n = 0;
                c.GetCount(ref n);
                if (n > 5) throw new IOException("Invalid PTP response parameter count");
                r.Parameters = new uint[n];
                for (uint i = 0; i < n; i++)
                {
                    var p = new Prop();
                    try
                    {
                        c.GetAt(i, ref p);
                        if (p.vt != 19) throw new IOException("Invalid PTP parameter type");
                        r.Parameters[i] = p.value;
                    }
                    finally { PropVariantClear(ref p); }
                }
                return r;
            }
            finally { Release(c, diagnostic); }
        }

        public MtpStart Begin(ushort opcode, uint[] parameters, byte[] outgoing, bool read)
        {
            IPortableDeviceValues q = null, v = null;
            IPortableDevicePropVariantCollection c = null;
            try
            {
                q = Command(outgoing != null ? 14u : read ? 13u : 12u, diagnostic);
                U(q, Mtp, 1001, opcode);
                c = Create<IPortableDevicePropVariantCollection>("08A99E2F-6D6D-4B80-AF5A-BAF2BCBE4CB9");
                foreach (uint n in parameters)
                {
                    var p = new Prop { vt = 19, value = n };
                    c.Add(ref p);
                }
                Key k = new Key(Mtp, 1002);
                q.SetIPortableDevicePropVariantCollectionValue(ref k, c);
                if (outgoing != null)
                {
                    k = new Key(Mtp, 1007);
                    q.SetUnsignedLargeIntegerValue(ref k, (ulong)outgoing.Length);
                }
                v = Send(q);
                var result = new MtpStart();
                if (!read && outgoing == null) { result.ImmediateReply = Response(v); return result; }
                result.Context = S(v, 1006);
                result.Optimal = U(v, 1013);
                if (read)
                {
                    k = new Key(Mtp, 1007);
                    v.GetUnsignedLargeIntegerValue(ref k, out result.Total);
                }
                return result;
            }
            finally { Release(c, diagnostic); Release(v, diagnostic); Release(q, diagnostic); }
        }

        public byte[] Read(string context, uint count)
        {
            IPortableDeviceValues q = null, v = null;
            IntPtr pointer = IntPtr.Zero;
            try
            {
                if (count == 0 || count > 65536)
                    throw new ArgumentOutOfRangeException("count");
                q = Command(15, diagnostic);
                S(q, Mtp, 1006, context);
                U(q, Mtp, 1008, count);
                var buffer = new byte[count];
                Key k = new Key(Mtp, 1012);
                q.SetBufferValue(ref k, ref buffer[0], count);
                v = Send(q);
                uint received = U(v, 1009), length;
                v.GetBufferValue(ref k, out pointer, out length);
                if (received > count || received > length || (received != 0 && pointer == IntPtr.Zero))
                    throw new IOException("Invalid WPD read buffer/count");
                var data = new byte[received];
                if (received != 0) Marshal.Copy(pointer, data, 0, data.Length);
                return data;
            }
            finally
            {
                if (pointer != IntPtr.Zero) Marshal.FreeCoTaskMem(pointer);
                Release(v, diagnostic);
                Release(q, diagnostic);
            }
        }

        public uint Write(string context, byte[] bytes, int offset, uint count)
        {
            IPortableDeviceValues q = null, v = null;
            try
            {
                q = Command(16, diagnostic);
                S(q, Mtp, 1006, context);
                U(q, Mtp, 1010, count);
                Key k = new Key(Mtp, 1012);
                q.SetBufferValue(ref k, ref bytes[offset], count);
                v = Send(q);
                return U(v, 1011);
            }
            finally { Release(v, diagnostic); Release(q, diagnostic); }
        }

        public Reply End(string context)
        {
            IPortableDeviceValues q = null, v = null;
            try
            {
                q = Command(17, diagnostic);
                S(q, Mtp, 1006, context);
                v = Send(q);
                return Response(v);
            }
            finally { Release(v, diagnostic); Release(q, diagnostic); }
        }
        public void Cancel()
        {
            if (device != null) device.Cancel();
        }
        public void Close()
        {
            var closing = device;
            device = null;
            if (closing != null)
            {
                try { closing.Close(); }
                finally { Release(closing, diagnostic); }
            }
        }
    }
}
