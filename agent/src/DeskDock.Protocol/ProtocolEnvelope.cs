using System.Text.Json;

namespace DeskDock.Protocol;

/// <summary>
/// Versioned JSON message envelope exchanged between the Android dock and Windows agent.
/// </summary>
public sealed record ProtocolEnvelope(
    string Type,
    int Version,
    string Id,
    DateTimeOffset Timestamp,
    string Action,
    JsonElement Payload)
{
    public static ProtocolEnvelope Create(string type, string action, object? payload = null, string? id = null)
    {
        var payloadElement = JsonSerializer.SerializeToElement(payload ?? new { }, ProtocolConstants.JsonOptions);
        return new ProtocolEnvelope(
            Type: type,
            Version: ProtocolConstants.CurrentVersion,
            Id: id ?? Guid.NewGuid().ToString(),
            Timestamp: DateTimeOffset.UtcNow,
            Action: action,
            Payload: payloadElement);
    }

    public string ToJson() => JsonSerializer.Serialize(this, ProtocolConstants.JsonOptions);

    public static ProtocolEnvelope? FromJson(string json) =>
        JsonSerializer.Deserialize<ProtocolEnvelope>(json, ProtocolConstants.JsonOptions);
}

