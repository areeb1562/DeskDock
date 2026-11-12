using DeskDock.Protocol;

namespace DeskDock.Core.Tests;

public class ProtocolEnvelopeTests
{
    [Fact]
    public void Envelope_RoundTripsThroughJson_PreservingVersionAndAction()
    {
        var envelope = ProtocolEnvelope.Create(
            MessageTypes.Command,
            ProtocolActions.AudioSetVolume,
            new { value = 65 },
            id: "test-id-1");

        var json = envelope.ToJson();
        var decoded = ProtocolEnvelope.FromJson(json);

        Assert.NotNull(decoded);
        Assert.Equal(MessageTypes.Command, decoded.Type);
        Assert.Equal(ProtocolConstants.CurrentVersion, decoded.Version);
        Assert.Equal("test-id-1", decoded.Id);
        Assert.Equal(ProtocolActions.AudioSetVolume, decoded.Action);
        Assert.Equal(65, decoded.Payload.GetProperty("value").GetInt32());
    }

    [Fact]
    public void AllowlistedCommands_DoesNotAcceptArbitraryShellAction()
    {
        Assert.Contains(ProtocolActions.AudioSetVolume, ProtocolActions.AllowlistedCommands);
        Assert.DoesNotContain("system.exec_shell", ProtocolActions.AllowlistedCommands);
    }
}

