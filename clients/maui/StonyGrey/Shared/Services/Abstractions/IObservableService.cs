// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

namespace StonyGrey.Shared.Services.Abstractions;

/// <summary>
/// A service whose state is a current value and a stream of changes. <see
/// cref="State"/> is the current value, and a new subscriber receives it at
/// once.
/// </summary>
public interface IObservableService<out TState> : IService, IObservable<TState>
{
    TState State { get; }
}
