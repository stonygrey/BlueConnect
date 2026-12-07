// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using StonyGrey.McuMgr;

namespace Zaffre.Management;

/// <summary>
/// The sentence shown for an error a device returned. MCUmgr's general codes
/// are the values of <c>enum mcumgr_err_t</c> in Zephyr's
/// <c>mgmt/mcumgr/mgmt/mgmt_defines.h</c>. A code that a command group
/// defines keeps the library's own message, which names the group.
/// </summary>
public static class ErrorText
{
    /// <summary>MCUmgr's general code for a group or a command the device does not serve.</summary>
    public const int NotSupported = 8;

    public static string For(McuMgrException exception) => exception.Group is not null
        ? exception.Message
        : exception.Code switch
        {
            1 => "The device reported an error and gave no reason.",
            2 => "The device does not have the memory to run this command.",
            3 => "The device refused a value that was sent to it.",
            4 => "The device gave up waiting while it ran this command.",
            5 => "The device has nothing with that name.",
            6 => "The device is not in a state to run this command.",
            7 => "The reply does not fit in the device's MCUmgr buffer.",
            NotSupported => "The device's firmware does not serve this command.",
            9 => "The device received a request that was damaged.",
            10 => "The device is busy with another request.",
            11 => "The device refused access.",
            12 => "The device's MCUmgr protocol is older than this app's.",
            13 => "The device's MCUmgr protocol is newer than this app's.",
            _ => exception.Message,
        };
}
