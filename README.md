# CoreSpine

Unified multi-industry tracking protocol that aggregates cross-sector supply chain data into tokenized synthetic indices. CoreSpine is the canonical provenance spine — a single on-chain source of truth for commodity flows across eight industry sectors, backed by staked data providers, attested records, and composable synthetic indices.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
  - [Sectors](#sectors)
  - [Data Providers](#data-providers)
  - [Supply Chain Records](#supply-chain-records)
  - [Attestation](#attestation)
  - [Synthetic Indices](#synthetic-indices)
  - [Epoch System](#epoch-system)
  - [Governance](#governance)
  - [Slashing](#slashing)
- [Contract Reference](#contract-reference)
  - [Constants](#constants)
  - [Admin Functions](#admin-functions)
  - [Sector Management](#sector-management)
  - [Provider Registration and Staking](#provider-registration-and-staking)
  - [Supply Chain Record Submission](#supply-chain-record-submission)
  - [Attestation Functions](#attestation-functions)
  - [Synthetic Index Management](#synthetic-index-management)
  - [Epoch Management](#epoch-management)
  - [Governance Functions](#governance-functions)
  - [Slash and Penalty](#slash-and-penalty)
  - [Read-Only Functions](#read-only-functions)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

CoreSpine is a Clarity smart contract deployed on the Stacks blockchain. It enables data providers across multiple industries to submit authenticated supply chain provenance records, have those records attested by peers, and contribute to composable synthetic indices that represent cross-sector economic activity. Index tokens are minted against STX collateral and are transferable between holders.

The protocol is epoch-driven. Each epoch spans 144 blocks (~24 hours). At epoch close, a snapshot is archived on-chain and the global Spine Index can be rebalanced to reflect the latest aggregate provenance data.

---

## Features

- Eight pre-registered canonical industry sectors with configurable basis-point weights
- Staked data provider registration with on-chain reputation tracking
- Immutable supply chain record submission with multi-party attestation (up to 10 attestors per record)
- Finalization gate requiring a minimum of 3 independent attestations before a record is locked
- Composable synthetic indices with per-sector weight allocations
- STX-collateralized index token minting and redemption (1 uSTX : 1 token unit)
- Epoch-based archival snapshots of protocol state
- Stake-weighted on-chain governance with proposal and voting mechanics
- Slashing mechanism at 5% (500 bps) of provider stake for malicious behavior
- Multi-admin governance layer with contract-owner-controlled admin management
- Emergency pause capability for the contract owner and admins
- Fully queryable read-only surface covering all protocol state

---

## Architecture

### Sectors

Eight sectors are pre-registered at deployment with the following basis-point allocations (out of 10,000):

| ID | Sector        | Weight (bps) |
|----|---------------|--------------|
| 1  | Agriculture   | 1250         |
| 2  | Energy        | 1250         |
| 3  | Logistics     | 1250         |
| 4  | Manufacturing | 1250         |
| 5  | Pharma        | 1250         |
| 6  | Technology    | 1250         |
| 7  | Finance       | 625          |
| 8  | Retail        | 625          |

The remaining 1,250 bps are reserved for future sectors registered via `register-sector`. Admins may update weights and deactivate sectors at any time.

### Data Providers

Any principal may register as a data provider by staking a minimum of 1,000,000 uSTX (1 STX). Providers are assigned to a single sector on registration. Their on-chain reputation score (0–1000, initialized at 500) is updated automatically with each attestation outcome on their records. Providers may increase their stake at any time. Stake is only withdrawable after the provider has been deactivated by an admin or the contract owner.

### Supply Chain Records

Active providers submit records describing a commodity movement: origin, destination, quantity, and unit price. A value score is computed as `(quantity * unit-price) / 1,000,000`. Records are associated with the current epoch and are not finalized until they meet the attestation threshold.

### Attestation

Any active provider other than the record's submitter may attest to a record with a confirmed/rejected flag and a confidence score (1–100). Each attestation updates the submitter's reputation. Once a record has at least 3 attestations, it may be finalized by the submitter, an admin, or the contract owner. Finalized records are immutable.

### Synthetic Indices

Admins create named synthetic indices that define composite cross-sector scores. Each index has per-sector basis-point weight allocations. Index tokens are minted by transferring STX to the contract and burned to reclaim the underlying collateral. Tokens are transferable. Indices may be frozen, after which no weight changes or token minting is permitted.

### Epoch System

An epoch is 144 blocks long. Admins close epochs manually after the minimum block interval has elapsed. Closing an epoch archives a snapshot and increments the epoch counter. The global Spine Index (a fixed-point value with 6 decimal places, initialized at 1,000,000) is rebalanced by admins after each epoch close.

### Governance

Active providers and admins may submit governance proposals. Proposals expire after 7 epochs (1,008 blocks). Voting weight is proportional to a provider's stake divided by the minimum provider stake. Proposals require a simple majority of weighted votes to be marked executed. Execution marking is an admin-gated action; the contract does not automatically enforce proposal outcomes.

### Slashing

Admins may slash any active provider for fraudulent activity. The slash amount is 5% (500 bps) of the provider's current stake. Slashed funds remain in the treasury. If the remaining stake falls below the minimum, the provider is automatically deactivated.

---

## Contract Reference

### Constants

| Constant              | Value      | Description                                          |
|-----------------------|------------|------------------------------------------------------|
| `MIN-PROVIDER-STAKE`  | 1,000,000  | Minimum uSTX stake to register as a provider         |
| `EPOCH-BLOCKS`        | 144        | Blocks per epoch (~24 hours)                         |
| `MAX-ATTESTORS`       | 10         | Maximum attestors allowed per supply chain record    |
| `SLASH-RATE-BPS`      | 500        | Slash penalty in basis points (5%)                   |
| `MAX-WEIGHT-BPS`      | 10,000     | Denominator for all basis-point weight calculations  |

---

### Admin Functions

#### `add-admin`

```
(add-admin (new-admin principal)) -> (response bool uint)
```

Registers a new admin. Callable by the contract owner or an existing admin. Fails if the principal is already registered as an admin.

---

#### `remove-admin`

```
(remove-admin (target principal)) -> (response bool uint)
```

Deactivates an admin. Callable by the contract owner only.

---

#### `set-paused`

```
(set-paused (paused bool)) -> (response bool uint)
```

Pauses or unpauses the contract. When paused, all state-mutating provider and index operations revert. Callable by the contract owner or an admin.

---

### Sector Management

#### `register-sector`

```
(register-sector (sector-id uint) (name (string-ascii 64)) (weight-bps uint)) -> (response bool uint)
```

Registers a new industry sector with the given ID, name, and basis-point weight. `weight-bps` must not exceed 10,000. Callable by the contract owner or an admin.

---

#### `update-sector-weight`

```
(update-sector-weight (sector-id uint) (new-weight-bps uint)) -> (response bool uint)
```

Updates the basis-point weight of an existing sector. Callable by the contract owner or an admin.

---

#### `deactivate-sector`

```
(deactivate-sector (sector-id uint)) -> (response bool uint)
```

Marks a sector as inactive. Inactive sectors reject new record submissions and index weight assignments. Callable by the contract owner or an admin.

---

### Provider Registration and Staking

#### `register-provider`

```
(register-provider (sector-id uint)) -> (response bool uint)
```

Registers the caller as a data provider in the specified active sector. Transfers `MIN-PROVIDER-STAKE` (1 STX) from the caller to the contract. Fails if the contract is paused, the sector is inactive, or the caller is already registered.

---

#### `increase-stake`

```
(increase-stake (additional-stake uint)) -> (response uint uint)
```

Adds additional uSTX stake for the calling provider. Returns the new total stake. Fails if the contract is paused or the amount is zero.

---

#### `deactivate-provider`

```
(deactivate-provider (target principal)) -> (response bool uint)
```

Deactivates a provider. Callable by the contract owner or an admin.

---

#### `withdraw-stake`

```
(withdraw-stake) -> (response uint uint)
```

Withdraws the caller's full remaining stake. Only callable after the provider has been deactivated. Returns the refunded uSTX amount.

---

### Supply Chain Record Submission

#### `submit-record`

```
(submit-record
  (commodity   (string-ascii 64))
  (origin      (string-ascii 128))
  (destination (string-ascii 128))
  (quantity    uint)
  (unit-price  uint)
) -> (response uint uint)
```

Submits a new supply chain provenance record. `quantity` and `unit-price` must be greater than zero. All string fields must be non-empty. The caller must be an active provider whose sector is active. Returns the new record ID.

---

### Attestation Functions

#### `attest-record`

```
(attest-record (record-id uint) (confirmed bool) (confidence uint)) -> (response bool uint)
```

Attests to an existing, non-finalized record. `confidence` must be between 1 and 100 inclusive. The caller must be an active provider and may not attest their own record. Each principal may attest a given record only once. Updates the original provider's reputation score.

---

#### `finalize-record`

```
(finalize-record (record-id uint)) -> (response bool uint)
```

Finalizes a record, making it immutable. Requires at least 3 attestations. Callable by the record's submitter, an admin, or the contract owner.

---

### Synthetic Index Management

#### `create-index`

```
(create-index (name (string-ascii 64)) (description (string-ascii 256))) -> (response uint uint)
```

Creates a new synthetic index. Returns the new index ID. Callable by the contract owner or an admin.

---

#### `set-index-sector-weight`

```
(set-index-sector-weight (index-id uint) (sector-id uint) (weight-bps uint)) -> (response bool uint)
```

Sets the basis-point allocation of a sector within a synthetic index. The index must not be frozen and the sector must be active. Callable by the contract owner or an admin.

---

#### `freeze-index`

```
(freeze-index (index-id uint)) -> (response bool uint)
```

Permanently freezes a synthetic index. After freezing, no weight changes, minting, or composite score updates are permitted. Callable by the contract owner or an admin.

---

#### `mint-index-tokens`

```
(mint-index-tokens (index-id uint) (amount uint)) -> (response bool uint)
```

Mints index tokens for the caller at a 1:1 ratio with uSTX. Transfers `amount` uSTX to the contract and credits the caller's token balance. The index must not be frozen.

---

#### `burn-index-tokens`

```
(burn-index-tokens (index-id uint) (amount uint)) -> (response uint uint)
```

Burns index tokens and returns the equivalent uSTX to the caller. The caller must hold sufficient balance. Returns the redeemed uSTX amount.

---

#### `transfer-index-tokens`

```
(transfer-index-tokens (index-id uint) (recipient principal) (amount uint)) -> (response bool uint)
```

Transfers index tokens from the caller to a recipient. The caller must hold sufficient balance and may not transfer to themselves.

---

### Epoch Management

#### `close-epoch`

```
(close-epoch) -> (response uint uint)
```

Closes the current epoch and archives a snapshot. Requires that at least `EPOCH-BLOCKS` (144) blocks have elapsed since the epoch started. Increments the epoch counter and resets the epoch start block. Returns the new epoch number. Callable by the contract owner or an admin.

---

#### `rebalance-spine-index`

```
(rebalance-spine-index (new-score uint)) -> (response uint uint)
```

Sets the global Spine Index to `new-score`. `new-score` must be greater than zero. Returns the new score. Callable by the contract owner or an admin.

---

#### `update-index-composite-score`

```
(update-index-composite-score (index-id uint) (new-score uint)) -> (response bool uint)
```

Updates the composite score of a specific synthetic index. The index must not be frozen. Callable by the contract owner or an admin.

---

### Governance Functions

#### `submit-proposal`

```
(submit-proposal (description (string-ascii 256))) -> (response uint uint)
```

Submits a governance proposal. The description must be non-empty. Callable by active providers and admins when the contract is not paused. The proposal expires after 7 epochs. Returns the new proposal ID.

---

#### `vote-on-proposal`

```
(vote-on-proposal (proposal-id uint) (vote-for bool)) -> (response uint uint)
```

Casts a vote on an open, non-expired, non-executed proposal. Vote weight equals `stake-amount / MIN-PROVIDER-STAKE`. Each principal may vote once per proposal. Callable by active providers only. Returns the vote weight applied.

---

#### `mark-proposal-executed`

```
(mark-proposal-executed (proposal-id uint)) -> (response bool uint)
```

Marks a proposal as executed. Requires that `votes-for` strictly exceeds `votes-against`. Callable by the contract owner or an admin.

---

### Slash and Penalty

#### `slash-provider`

```
(slash-provider (target principal) (reason (string-ascii 128))) -> (response uint uint)
```

Slashes an active provider at `SLASH-RATE-BPS` (500 bps, 5%) of their current stake. Slashed funds remain in the treasury. If post-slash stake falls below the minimum, the provider is deactivated automatically. Returns the slashed amount in uSTX. Callable by the contract owner or an admin.

---

### Read-Only Functions

| Function | Parameters | Returns |
|---|---|---|
| `get-record` | `record-id uint` | Optional supply record tuple |
| `get-provider` | `who principal` | Optional provider tuple |
| `get-sector` | `sector-id uint` | Optional sector tuple |
| `get-synthetic-index` | `index-id uint` | Optional index tuple |
| `get-index-token-balance` | `index-id uint`, `holder principal` | Balance tuple (defaults to 0) |
| `get-attestation` | `record-id uint`, `attestor principal` | Optional attestation tuple |
| `get-epoch-snapshot` | `epoch-num uint` | Optional epoch snapshot tuple |
| `get-provider-reputation` | `who principal` | Optional reputation tuple |
| `get-governance-proposal` | `proposal-id uint` | Optional proposal tuple |
| `get-governance-vote` | `proposal-id uint`, `voter principal` | Optional vote tuple |
| `get-index-sector-weight` | `index-id uint`, `sector-id uint` | Optional weight tuple |
| `get-global-spine-index` | — | Current global spine index (uint) |
| `get-current-epoch` | — | Current epoch number (uint) |
| `get-total-records` | — | Total records submitted (uint) |
| `get-total-index-tokens` | — | Total index tokens in circulation (uint) |
| `get-treasury-balance` | — | Current treasury balance in uSTX (uint) |
| `get-contract-paused` | — | Contract paused state (bool) |
| `is-provider-active` | `who principal` | Active provider status (bool) |
| `is-admin-check` | `who principal` | Admin status (bool) |
| `get-sector-weighted-contribution` | `sector-id uint`, `base-score uint` | Optional weighted contribution (uint) |

---

## Error Codes

| Code | Constant               | Description                                              |
|------|------------------------|----------------------------------------------------------|
| u100 | ERR-NOT-AUTHORIZED     | Caller lacks permission for the operation                |
| u101 | ERR-NOT-FOUND          | Requested resource does not exist                        |
| u102 | ERR-ALREADY-EXISTS     | Resource already registered or action already performed  |
| u103 | ERR-INVALID-PARAMS     | One or more parameters failed validation                 |
| u104 | ERR-SECTOR-INACTIVE    | Target sector is not active                              |
| u105 | ERR-INDEX-FROZEN       | Target synthetic index is frozen                         |
| u106 | ERR-INSUFFICIENT-STAKE | Caller or target holds insufficient token balance        |
| u107 | ERR-EPOCH-NOT-CLOSED   | Minimum block interval for epoch close not yet elapsed   |
| u108 | ERR-ALREADY-ATTESTED   | Principal has already attested this record or voted      |
| u109 | ERR-WEIGHT-OVERFLOW    | Basis-point weight exceeds 10,000                        |
| u110 | ERR-ZERO-VALUE         | Amount or value must be greater than zero                |
| u111 | ERR-EPOCH-CLOSED       | Proposal has expired                                     |
| u112 | ERR-NOT-STAKED         | Provider is not staked (reserved)                        |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- Node.js 18+ (for Clarinet's test runner)
- Git

### Clone and Set Up

```bash
git clone <repository-url>
cd corespine
clarinet check
```

`clarinet check` parses and type-checks the contract. All checks must pass before running tests or deploying.

### Run Tests

```bash
clarinet test
```

To run tests with coverage:

```bash
clarinet test --coverage
```

### Start a Local Devnet Console

```bash
clarinet console
```

This launches a REPL with the contract deployed against a local simulated chain. Use it to call functions interactively:

```clarity
(contract-call? .corespine get-global-spine-index)
(contract-call? .corespine get-current-epoch)
```

---

## Deployment

### Clarinet.toml Configuration

Ensure the contract is declared in `Clarinet.toml`:

```toml
[contracts.corespine]
path = "contracts/corespine.clar"
clarity_version = 2
epoch = "2.5"
```

### Testnet Deployment

1. Configure your deployer account in `settings/Testnet.toml` with a funded STX address.

2. Deploy using the Clarinet CLI:

```bash
clarinet deployments generate --testnet --medium-strategy
clarinet deployments apply --testnet
```

3. Verify deployment by querying a read-only function via the Stacks API:

```
GET https://api.testnet.hiro.so/v2/contracts/call-read/<deployer-address>/corespine/get-global-spine-index
```

### Mainnet Deployment

1. Configure your deployer account in `settings/Mainnet.toml`.

2. Generate and review the deployment plan before applying:

```bash
clarinet deployments generate --mainnet --medium-strategy
```

3. Inspect the generated plan in `deployments/` and confirm all transactions are correct.

4. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

Deployment broadcasts a series of transactions including the contract publish and the initialization block that pre-registers the eight canonical sectors and sets the contract owner as the initial admin.

### Post-Deployment Checklist

- Confirm all eight sectors are registered by calling `get-sector` for IDs 1 through 8.
- Confirm the global Spine Index is initialized at `1000000` via `get-global-spine-index`.
- Confirm the contract owner is an active admin via `is-admin-check`.
- Register at least one additional admin via `add-admin` before transferring operational control.
- Register data providers and begin submitting records.

---

## Security Considerations

- **Admin key management.** The contract owner address is set at deployment time as `tx-sender` and cannot be changed. Secure the deployer private key. Add secondary admins before relying on operational use.
- **Epoch close is manual.** The `close-epoch` function is not automatically called. Off-chain automation or a governance process must trigger it to maintain epoch cadence.
- **Composite score integrity.** `rebalance-spine-index` and `update-index-composite-score` are admin-controlled inputs with no on-chain verification of the submitted value. The integrity of these scores depends on off-chain computation and the trustworthiness of the admin keyset.
- **Governance non-enforcement.** `mark-proposal-executed` flags a proposal as executed but does not enforce any on-chain action. Proposal outcomes must be manually applied by admins.
- **Slashing does not lock records.** Slashing a provider does not retroactively invalidate records they have submitted. Finalized records remain immutable regardless of provider status.
- **Token collateral is 1:1 uSTX.** Index token value does not float with composite score changes. Minting and redemption are always at par with the underlying STX collateral held in the contract.