// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

using Android.Bluetooth;
using Android.Content;

using Microsoft.Extensions.Logging;

using StonyGrey.BlueConnect.Abstractions;
using StonyGrey.BlueConnect.Core;

using JavaUuid = Java.Util.UUID;

namespace StonyGrey.BlueConnect.Droid;

/// <summary>
/// Android peripheral. The device is looked up from the adapter by address at
/// connect time. The GATT flow is connect, request MTU, discover services, and
/// subscribe to TX notifications.
/// </summary>
public class Peripheral : PeripheralBase, IThroughputControl
{
    private static readonly JavaUuid ClientCharacteristicConfigUuid = JavaUuid.FromString("00002902-0000-1000-8000-00805f9b34fb")!;

    private readonly JavaUuid _serviceUuid;
    private readonly JavaUuid _rxUuid;
    private readonly JavaUuid _txUuid;

    private const int RequestedMtu = 247;

    private readonly BleGattCallback _callback;

    private BluetoothGatt? _gatt;
    private BluetoothGattCharacteristic? _rx;
    private BluetoothGattCharacteristic? _tx;
    private TaskCompletionSource? _connectTcs;
    private TaskCompletionSource? _mtuTcs;
    private TaskCompletionSource? _servicesTcs;
    private TaskCompletionSource? _subscribeTcs;
    private TaskCompletionSource? _writeTcs;
    private TaskCompletionSource? _disconnectTcs;
    private volatile int _mtu = 23;

    internal Peripheral(Scanner scanner, IAdvertisement advertisement, BlueConnectOptions options)
        : base(scanner, advertisement, options)
    {
        _serviceUuid = JavaUuid.FromString(options.ServiceUuid.ToString())!;
        _rxUuid = JavaUuid.FromString(options.RxCharacteristicUuid.ToString())!;
        _txUuid = JavaUuid.FromString(options.TxCharacteristicUuid.ToString())!;
        _callback = new BleGattCallback(this);
    }

    public override int MTU => IsConnected ? Math.Max(20, _mtu - 3) : 0;

    protected override async Task ConnectCore(CancellationToken cancellationToken)
    {
        var manager = Android.App.Application.Context.GetSystemService(Context.BluetoothService) as BluetoothManager;
        var adapter = manager?.Adapter
            ?? throw new BleTransportException("Bluetooth is unavailable.");
        // The address is read for each attempt, because a recognized device
        // may have changed address since the last one.
        var address = Advertisement.PlatformId;
        using var device = adapter.GetRemoteDevice(address)
            ?? throw new BleTransportException($"'{address}' is not a valid device address.");

        _connectTcs = NewTcs();
        _gatt = device.ConnectGatt(Android.App.Application.Context, autoConnect: false, _callback, Android.Bluetooth.BluetoothTransports.Le)
            ?? throw new BleTransportException("ConnectGatt returned null.");
        await _connectTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);

        // MTU first so write chunking is correct before any traffic.
        _mtuTcs = NewTcs();
        if (_gatt.RequestMtu(RequestedMtu))
        {
            await _mtuTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
        }

        _servicesTcs = NewTcs();
        if (!_gatt.DiscoverServices())
        {
            throw new BleTransportException("Service discovery could not be started.");
        }

        await _servicesTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);

        var service = _gatt.GetService(_serviceUuid)
            ?? throw new BleTransportException($"Peripheral does not expose GATT service {Options.ServiceUuid}.");
        _rx = service.GetCharacteristic(_rxUuid)
            ?? throw new BleTransportException($"RX characteristic {Options.RxCharacteristicUuid} not found.");
        _tx = service.GetCharacteristic(_txUuid)
            ?? throw new BleTransportException($"TX characteristic {Options.TxCharacteristicUuid} not found.");

        if (!_gatt.SetCharacteristicNotification(_tx, true))
        {
            throw new BleTransportException("Enabling TX notifications failed.");
        }

        var descriptor = _tx.GetDescriptor(ClientCharacteristicConfigUuid)
            ?? throw new BleTransportException("TX CCCD descriptor not found.");

        _subscribeTcs = NewTcs();
        var enable = BluetoothGattDescriptor.EnableNotificationValue!.ToArray();
        if (OperatingSystem.IsAndroidVersionAtLeast(33))
        {
            if (_gatt.WriteDescriptor(descriptor, enable) != (int)CurrentBluetoothStatusCodes.Success)
            {
                throw new BleTransportException("Writing the TX CCCD failed to start.");
            }
        }
        else
        {
#pragma warning disable CA1422 // legacy path for API < 33
            descriptor.SetValue(enable);
            if (!_gatt.WriteDescriptor(descriptor))
            {
                throw new BleTransportException("Writing the TX CCCD failed to start.");
            }
#pragma warning restore CA1422
        }

        await _subscribeTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
    }

    protected override async Task DisconnectCore(CancellationToken cancellationToken)
    {
        if (_gatt is not { } gatt)
        {
            return;
        }

        _disconnectTcs = NewTcs();
        gatt.Disconnect();
        try
        {
            await _disconnectTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            CloseGatt();
        }
    }

    /// <summary>
    /// Android grants a 7.5 to 15 ms connection interval on this request and
    /// keeps 30 to 50 ms without it.
    /// </summary>
    public Task RequestHighThroughput(CancellationToken cancellationToken = default)
    {
        _gatt?.RequestConnectionPriority(GattConnectionPriority.High);
        return Task.CompletedTask;
    }

    protected override async Task WriteChunk(byte[] chunk, bool acknowledged, CancellationToken cancellationToken)
    {
        if (_gatt is not { } gatt || _rx is not { } rx)
        {
            throw new InvalidOperationException("Peripheral is not connected.");
        }

        // Android calls OnCharacteristicWrite for both write types: after the
        // device's response for the default type, and once the value has been
        // handed to the controller for the other.
        var type = acknowledged ? GattWriteType.Default : GattWriteType.NoResponse;
        _writeTcs = NewTcs();
        if (OperatingSystem.IsAndroidVersionAtLeast(33))
        {
            if (gatt.WriteCharacteristic(rx, chunk, (int)type) != (int)CurrentBluetoothStatusCodes.Success)
            {
                throw new BleTransportException("Write to RX failed to start.");
            }
        }
        else
        {
#pragma warning disable CA1422 // legacy path for API < 33
            rx.SetValue(chunk);
            rx.WriteType = type;
            if (!gatt.WriteCharacteristic(rx))
            {
                throw new BleTransportException("Write to RX failed to start.");
            }
#pragma warning restore CA1422
        }

        await _writeTcs.Task.WaitAsync(cancellationToken).ConfigureAwait(false);
    }

    protected override void AbortConnect()
    {
        if (_gatt is { } gatt)
        {
            try
            {
                gatt.Disconnect();
            }
            catch (Exception ex)
            {
                // The adapter may already be off.
                Logger.Here().LogInformation(ex, "Disconnecting '{Device}' during abort failed.", Advertisement.LocalName);
            }

            CloseGatt();
        }
    }

    protected override void ReleaseCore()
    {
        CloseGatt();
        _callback.Dispose();
    }

    private void CloseGatt()
    {
        // Interlocked claims make teardown exactly-once even when a requested
        // disconnect, an unexpected-drop callback, and disposal race.
        Interlocked.Exchange(ref _rx, null)?.Dispose();
        Interlocked.Exchange(ref _tx, null)?.Dispose();
        if (Interlocked.Exchange(ref _gatt, null) is { } gatt)
        {
            try
            {
                gatt.Close();
            }
            catch (Exception ex)
            {
                // Already closed.
                Logger.Here().LogDebug(ex, "Closing GATT for '{Device}' failed.", Advertisement.LocalName);
            }

            gatt.Dispose();
        }
    }

    private void HandleConnectionStateChange(GattStatus status, ProfileState newState)
    {
        switch (newState)
        {
            case ProfileState.Connected when status == GattStatus.Success:
                _connectTcs?.TrySetResult();
                break;

            case ProfileState.Disconnected:
                if (_disconnectTcs is { Task.IsCompleted: false } expected)
                {
                    expected.TrySetResult();
                    return;
                }

                // The state changes before whatever is in flight fails, so
                // the code that catches the failure reads the new state.
                OnUnexpectedDisconnect();
                var failure = new BleTransportException($"Peripheral disconnected: {status}.");
                _connectTcs?.TrySetException(failure);
                _mtuTcs?.TrySetException(failure);
                _servicesTcs?.TrySetException(failure);
                _subscribeTcs?.TrySetException(failure);
                _writeTcs?.TrySetException(failure);
                break;
        }
    }

    private void HandleMtuChanged(int mtu, GattStatus status)
    {
        if (status == GattStatus.Success)
        {
            _mtu = mtu;
        }
        else
        {
            // Not fatal; the default (23) applies.
            Logger.Here().LogInformation("MTU negotiation with '{Device}' failed ({Status}); using the default.", Advertisement.LocalName, status);
        }

        _mtuTcs?.TrySetResult();
    }

    private void HandleServicesDiscovered(GattStatus status)
        => Complete(_servicesTcs, status, "Service discovery");

    private void HandleDescriptorWrite(GattStatus status)
        => Complete(_subscribeTcs, status, "CCCD write");

    private void HandleCharacteristicWrite(GattStatus status)
        => Complete(_writeTcs, status, "Characteristic write");

    private void HandleNotification(byte[] value) => EnqueueReceived(value);

    private static void Complete(TaskCompletionSource? tcs, GattStatus status, string operation)
    {
        if (tcs is null)
        {
            return;
        }

        if (status == GattStatus.Success)
        {
            tcs.TrySetResult();
        }
        else
        {
            tcs.TrySetException(new BleTransportException($"{operation} failed: {status}."));
        }
    }

    private static TaskCompletionSource NewTcs() => new(TaskCreationOptions.RunContinuationsAsynchronously);

    private sealed class BleGattCallback(Peripheral owner) : BluetoothGattCallback
    {
        public override void OnConnectionStateChange(BluetoothGatt? gatt, GattStatus status, ProfileState newState)
            => owner.HandleConnectionStateChange(status, newState);

        public override void OnMtuChanged(BluetoothGatt? gatt, int mtu, GattStatus status)
            => owner.HandleMtuChanged(mtu, status);

        public override void OnServicesDiscovered(BluetoothGatt? gatt, GattStatus status)
            => owner.HandleServicesDiscovered(status);

        public override void OnDescriptorWrite(BluetoothGatt? gatt, BluetoothGattDescriptor? descriptor, GattStatus status)
            => owner.HandleDescriptorWrite(status);

        public override void OnCharacteristicWrite(BluetoothGatt? gatt, BluetoothGattCharacteristic? characteristic, GattStatus status)
            => owner.HandleCharacteristicWrite(status);

        // API 33+ delivers the payload directly; the legacy overload must not
        // also enqueue on those versions or notifications would double up.
        public override void OnCharacteristicChanged(BluetoothGatt gatt, BluetoothGattCharacteristic characteristic, byte[] value)
            => owner.HandleNotification(value);

        public override void OnCharacteristicChanged(BluetoothGatt? gatt, BluetoothGattCharacteristic? characteristic)
        {
            if (OperatingSystem.IsAndroidVersionAtLeast(33))
            {
                return;
            }

#pragma warning disable CA1422 // legacy path for API < 33
            if (characteristic?.GetValue() is { } value)
            {
                owner.HandleNotification(value);
            }
#pragma warning restore CA1422
        }
    }
}
