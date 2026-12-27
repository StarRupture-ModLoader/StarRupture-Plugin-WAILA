#pragma once

/// @file
/// What a crafting machine's card reports, free of game types so the unit tests can build it.

#include <cstdint>

namespace Waila
{
	/// What a crafting machine is doing, as its card says it.
	enum class MachineState : uint8_t
	{
		NoRecipe,
		NoPower,
		OutputFull,
		Starved,
		Working
	};

	/// The state of a crafting machine. Whether its recipe takes inputs plays no
	/// part: drills and extractors take none.
	/// @param hasRecipe The machine has a recipe; without one the other flags are ignored.
	/// @return The first that applies: no recipe, no power, output full, starved, working.
	inline MachineState MachineStateOf(bool hasRecipe, bool noPower, bool outputFull, bool missingItems)
	{
		if (!hasRecipe) return MachineState::NoRecipe;
		if (noPower) return MachineState::NoPower;
		if (outputFull) return MachineState::OutputFull;
		if (missingItems) return MachineState::Starved;
		return MachineState::Working;
	}
}
