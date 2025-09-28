// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import { SelfVerificationRoot } from "@selfxyz/contracts/contracts/abstract/SelfVerificationRoot.sol";
import { ISelfVerificationRoot } from "@selfxyz/contracts/contracts/interfaces/ISelfVerificationRoot.sol";
import { SelfStructs } from "@selfxyz/contracts/contracts/libraries/SelfStructs.sol";
import { SelfUtils } from "@selfxyz/contracts/contracts/libraries/SelfUtils.sol";
import { IIdentityVerificationHubV2 } from "@selfxyz/contracts/contracts/interfaces/IIdentityVerificationHubV2.sol";

/**
 * @title TestSelfVerificationRoot
 * @notice Test implementation of SelfVerificationRoot for testing purposes
 * @dev This contract provides a concrete implementation of the abstract SelfVerificationRoot
 */
contract ProofOfHuman is SelfVerificationRoot {
    // Storage for testing purposes
    bool public verificationSuccessful;
    ISelfVerificationRoot.GenericDiscloseOutputV2 public lastOutput;
    bytes public lastUserData;
    SelfStructs.VerificationConfigV2 public verificationConfig;
    bytes32 public verificationConfigId;
    address public lastUserAddress;
    mapping(uint256 => address) public null_walletaddress;
    mapping(address => bool) public is_wallet_valid;
    // Events for testing
    event VerificationCompleted(ISelfVerificationRoot.GenericDiscloseOutputV2 output, bytes userData,uint256 ournullifier,address walletAddress);

    
    constructor(
        address identityVerificationHubV2Address,
        uint256 scope,
        SelfUtils.UnformattedVerificationConfigV2 memory _verificationConfig
    )
        SelfVerificationRoot(identityVerificationHubV2Address, scope)
    {
        verificationConfig = SelfUtils.formatVerificationConfigV2(_verificationConfig);
        verificationConfigId =
            IIdentityVerificationHubV2(identityVerificationHubV2Address).setVerificationConfigV2(verificationConfig);
    }
    
    function valid_wallet(address wallet) public returns (bool){
        return is_wallet_valid[wallet];
        // return m.creator;
    }

    

    function customVerificationHook(
        ISelfVerificationRoot.GenericDiscloseOutputV2 memory output,
        bytes memory userData
    )
        internal
        override
    {
        verificationSuccessful = true;
        lastOutput = output;
        lastUserData = userData;
        lastUserAddress = address(uint160(output.userIdentifier));
        address walletAddress = address(bytes20(bytes(lastUserData)));
        uint256 nullifier=uint256(output.nullifier);
        // address walletAddress = abi.decode(userData, (address));
        if (null_walletaddress[nullifier]==address(0)){
            null_walletaddress[nullifier]=lastUserAddress;
            is_wallet_valid[lastUserAddress]=true;
        }
        else{
            if(null_walletaddress[nullifier]!=lastUserAddress){
                is_wallet_valid[lastUserAddress]=false;
            }
            else{
                is_wallet_valid[lastUserAddress]=true;
            }
        }
       
        emit VerificationCompleted(output, userData,nullifier,lastUserAddress);
        require(is_wallet_valid[lastUserAddress], "Invalid wallet");
    }

    
    function setScope(uint256 newScope) external {
        _setScope(newScope);
    }

    function setConfigId(bytes32 configId) external {
        verificationConfigId = configId;
    }

    function getConfigId(
        bytes32, /* destinationChainId */
        bytes32, /* userIdentifier */
        bytes memory /* userDefinedData */
    )
        public
        view
        override
        returns (bytes32)
    {
        return verificationConfigId;
    }
}
