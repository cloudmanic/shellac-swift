//
// RPC.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// An error Core returned for a call. `kind` is Core's stable word for it (`not_found`,
/// `conflict`, `unavailable`, ...), which is what callers should branch on.
public struct RPCError: Error, Equatable, Sendable, CustomStringConvertible {
    public var code: Int
    public var message: String
    public var kind: String?
    public var hint: String?

    /// Builds an error from its parts.
    public init(code: Int, message: String, kind: String? = nil, hint: String? = nil) {
        self.code = code
        self.message = message
        self.kind = kind
        self.hint = hint
    }

    /// The message, plus Core's hint when it gave one.
    public var description: String {
        if let hint, !hint.isEmpty { return "\(message) (\(hint))" }
        return message
    }
}

/// A JSON-RPC message received from Core.
public enum RPCMessage: Equatable, Sendable {
    /// The answer to a call we made.
    case response(id: Int, result: Result<JSONValue, RPCError>)
    /// A message Core sent on its own (`event`, `heartbeat`, `missed`).
    case notification(method: String, params: JSONValue)

    /// Parses one JSON-RPC message. A message with an id is a response; one with a method
    /// and no id is a notification.
    public static func parse(_ data: Data) throws -> RPCMessage {
        let root = try JSONDecoder().decode(JSONValue.self, from: data)
        if let id = root["id"]?.intValue {
            if let err = root["error"], !err.isNull {
                let rpcError = RPCError(
                    code: err["code"]?.intValue ?? 0,
                    message: err["message"]?.stringValue ?? "unknown error",
                    kind: err["data"]?["kind"]?.stringValue,
                    hint: err["data"]?["hint"]?.stringValue
                )
                return .response(id: id, result: .failure(rpcError))
            }
            return .response(id: id, result: .success(root["result"] ?? .null))
        }
        guard let method = root["method"]?.stringValue else {
            throw RPCParseError.notAMessage
        }
        return .notification(method: method, params: root["params"] ?? .null)
    }
}

/// Raised when bytes on channel 0 are valid JSON but not a JSON-RPC message.
public enum RPCParseError: Error {
    case notAMessage
}

/// Builds the bytes of a JSON-RPC request.
public enum RPCRequest {
    /// Encodes one call as a single line of JSON, without the trailing newline.
    public static func encode(id: Int, method: String, params: JSONValue) throws -> Data {
        let body: JSONValue = [
            "jsonrpc": "2.0",
            "id": .number(Double(id)),
            "method": .string(method),
            "params": params,
        ]
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(body)
    }
}
