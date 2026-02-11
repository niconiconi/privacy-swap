// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {PrivacySwap} from "../src/PrivacySwap.sol";

contract Deploy is Script {
    function run() external {
        address ocash = vm.envAddress("OCASH_CONTRACT");
        address smartRouter = vm.envAddress("SMART_ROUTER");
        address owner = vm.envAddress("OWNER");
        address relayer = vm.envAddress("RELAYER");

        vm.startBroadcast();

        PrivacySwap privacySwap = new PrivacySwap(ocash, smartRouter, owner);
        privacySwap.setRelayer(relayer, true);

        vm.stopBroadcast();

        console.log("PrivacySwap deployed at:", address(privacySwap));
        console.log("  OCash:", ocash);
        console.log("  SmartRouter:", smartRouter);
        console.log("  Owner:", owner);
        console.log("  Relayer:", relayer);
    }
}
