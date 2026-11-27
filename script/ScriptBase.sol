// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Minimal Foundry script cheatcode surface (no forge-std dependency).
interface VmScript {
    function startBroadcast() external;
    function stopBroadcast() external;
    function envAddress(string calldata name) external returns (address);
    function envUint(string calldata name) external returns (uint256);
    function envOr(string calldata name, uint256 defaultValue) external returns (uint256);
}

abstract contract ScriptBase {
    VmScript internal constant vm = VmScript(address(uint160(uint256(keccak256("hevm cheat code")))));
}
