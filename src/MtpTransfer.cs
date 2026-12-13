using System;
using System.IO;
using System.Collections.Generic;

// This boundary is also used by offline tests; the state machine never calls COM directly.
internal interface IMtpTransport
{
    MtpStart Begin(ushort opcode, uint[] parameters, byte[] outgoing, bool read);
    byte[] Read(string context, uint count);
    uint Write(string context, byte[] bytes, int offset, uint count);
    WpdPtp.Reply End(string context);
    void Cancel();
    void Close();
}

internal sealed class MtpStart
{
    public string Context;
    public uint Optimal;
    public ulong Total;
    public WpdPtp.Reply ImmediateReply;
}

internal sealed class MtpTransfer : IDisposable
{
    // A hard ceiling for the flag reader, including mismatched packets drained on error.
    public const int MaximumReadBytes = 65536;
    readonly IMtpTransport transport;
    readonly Action<string> diagnostic;
    readonly List<string> cleanupErrors = new List<string>();
    bool closed, faulted;
    public bool IsFaulted { get { return faulted; } }
    public string State { get; private set; }
    public string[] CleanupErrors { get { return cleanupErrors.ToArray(); } }

    public MtpTransfer(IMtpTransport transport, Action<string> diagnostic)
    {
        if (transport == null) throw new ArgumentNullException("transport");
        this.transport = transport;
        this.diagnostic = diagnostic;
        State = "Ready";
    }

    void Log(string message)
    {
        if (diagnostic != null) try { diagnostic(message); } catch (Exception) { }
    }

    void CleanupError(string operation, Exception error, Exception primary)
    {
        string message = operation + ": " + error.GetType().Name + ": " + error.Message;
        cleanupErrors.Add(message);
        if (primary != null) primary.Data["MtpCleanup." + operation] = message;
        Log("MTP_CLEANUP_ERROR " + message);
    }

    void CloseOnce(Exception primary)
    {
        if (closed) return;
        // Never repeat a failed Close against a possibly released COM object.
        closed = true;
        try { transport.Close(); Log("MTP_CLOSE completed"); }
        catch (Exception error) { CleanupError("Close", error, primary); }
    }

    public WpdPtp.Reply Execute(ushort opcode, uint[] parameters, byte[] outgoing,
        bool read, int? expectedReadLength, int maxReadLength)
    {
        if (faulted) throw new InvalidOperationException("MTP session faulted; reopen a new connection before further commands.");
        if (closed) throw new ObjectDisposedException("MtpTransfer");
        if (parameters == null) throw new ArgumentNullException("parameters");
        if (parameters.Length > 5) throw new ArgumentException("Too many PTP parameters");
        if (outgoing != null && read) throw new ArgumentException("A data phase has only one direction");
        if (maxReadLength < 0 || maxReadLength > MaximumReadBytes)
            throw new ArgumentOutOfRangeException("maxReadLength");
        if (expectedReadLength.HasValue && (!read || expectedReadLength.Value < 0 || expectedReadLength.Value > maxReadLength))
            throw new ArgumentOutOfRangeException("expectedReadLength");
        bool started = false, completed = false;
        string context = null;
        try
        {
            // A throwing Begin may already have submitted the command to the device.
            started = true;
            State = "Begin";
            MtpStart begin = transport.Begin(opcode, parameters, outgoing, read);
            if (begin == null) throw new IOException("Missing MTP begin response");
            if (!read && outgoing == null)
            {
                if (begin.ImmediateReply == null) throw new IOException("Missing MTP response");
                completed = true;
                State = "Completed";
                return begin.ImmediateReply;
            }
            context = begin.Context;
            if (String.IsNullOrEmpty(context)) throw new IOException("Missing MTP transfer context");
            uint optimal = begin.Optimal;
            if (optimal == 0 || optimal > 65536) optimal = 65536;
            ulong total = begin.Total;
            if (read && total > (ulong)maxReadLength)
                throw new IOException("Announced transfer size " + total + " exceeds read limit " + maxReadLength);

            bool mismatch = read && expectedReadLength.HasValue && total != (ulong)expectedReadLength.Value;
            if (mismatch)
                Log("MTP_LENGTH_MISMATCH expected=" + expectedReadLength.Value + " announced=" + total +
                    "; drain bounded data, END once, then close");
            byte[] data = read && !mismatch ? new byte[(int)total] : new byte[0];
            if (outgoing != null)
            {
                State = "Write";
                int offset = 0;
                while (offset < outgoing.Length)
                {
                    uint size = (uint)Math.Min((int)optimal, outgoing.Length - offset);
                    uint written = transport.Write(context, outgoing, offset, size);
                    if (written == 0 || written > size) throw new IOException("Invalid write length: " + written);
                    offset += (int)written;
                }
            }
            if (read)
            {
                State = mismatch ? "Drain" : "Read";
                int offset = 0;
                while ((ulong)offset < total)
                {
                    uint size = (uint)Math.Min((ulong)optimal, total - (ulong)offset);
                    byte[] chunk = transport.Read(context, size);
                    if (chunk == null || chunk.Length == 0 || (ulong)chunk.Length > size)
                        throw new IOException("Invalid or truncated read chunk");
                    if (!mismatch) Buffer.BlockCopy(chunk, 0, data, offset, chunk.Length);
                    offset += chunk.Length;
                    if(total>65536 && offset%4194304==0)Log("MTP_READ_PROGRESS bytes="+offset+"/"+total);
                }
            }
            // END is valid only after the data phase is fully consumed; never issue it in finally.
            State = "End";
            WpdPtp.Reply reply = transport.End(context);
            if (reply == null) throw new IOException("Missing MTP end response");
            completed = true;
            State = "Completed";
            if (mismatch)
                throw new IOException("Unexpected transfer size: expected " + expectedReadLength.Value +
                    ", received " + total + "; bounded data drained and END completed (response 0x" + reply.Code.ToString("X4") + ").");
            reply.Data = data;
            return reply;
        }
        catch (Exception primary)
        {
            string failedAt = State;
            faulted = true;
            State = "Faulted";
            primary.Data["MtpPhase"] = failedAt;
            primary.Data["MtpEndCompleted"] = completed;
            Log("MTP_FAILURE phase=" + failedAt + " end_completed=" + completed + ": " + primary.Message);
            if (started && !completed)
            {
                try { transport.Cancel(); Log("MTP_CANCEL returned; device recovery is unverified"); }
                catch (Exception error) { CleanupError("Cancel", error, primary); }
            }
            CloseOnce(primary);
            throw;
        }
    }

    public void Dispose()
    {
        CloseOnce(null);
        if (!faulted) State = "Closed";
    }
}
