// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "../lib/openzeppelin-contracts/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "../lib/openzeppelin-contracts/contracts/access/Ownable.sol";

/// @title Mock Token
/// @notice Mintable ERC-20 used as a staking or reward token in local tests.
contract MockToken is ERC20, Ownable {
    /// @notice Creates a test token and mints the initial supply to the deployer.
    /// @param name Token display name.
    /// @param symbol Token ticker.
    /// @param initialSupply Initial supply in whole tokens.
    constructor(string memory name, string memory symbol, uint256 initialSupply)
        ERC20(name, symbol)
        Ownable(msg.sender)
    {
        _mint(msg.sender, initialSupply * 10 ** decimals());
    }

    /// @notice Mints tokens to an account. Only the owner can mint.
    /// @param to Address receiving the tokens.
    /// @param amount Amount to mint in base units.
    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }

    /// @notice Burns tokens from the caller's balance.
    /// @param amount Amount to burn in base units.
    function burn(uint256 amount) external {
        _burn(msg.sender, amount);
    }
}
