// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace Zaffre.Services.Abstractions;

/// <summary>
/// What <c>NoiseMcuMgrTransport.Exchange</c> throws in place of an <see
/// cref="InvalidOperationException"/>, with the same message. <c>McuMgrClient</c>
/// 0.1.0 catches an <see cref="InvalidOperationException"/> from its
/// transport and throws "The reply's CBOR body could not be read: " and the
/// message, although no reply arrived. This type does not derive from <see
/// cref="InvalidOperationException"/>, so <c>McuMgrClient</c> does not catch
/// it, and the app and the tool show the message alone. <see
/// cref="Exception.InnerException"/> is the exception that was replaced.
///
/// The type is not needed once Zaffre.Core references a StonyGrey.McuMgr
/// whose <c>McuMgrClient.Send</c> has the exchange outside the <c>try</c>
/// that reads the reply.
/// </summary>
public sealed class McuMgrTransportException(string message, Exception innerException)
    : Exception(message, innerException);
