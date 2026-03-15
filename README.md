# DeansList

A transparent on-chain system for academic achievement recognition and grant-award distribution, built on the Stacks blockchain using Clarity smart contracts.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Contract Functions](#contract-functions)
  - [Admin: Evaluator Management](#admin-evaluator-management)
  - [Student Registration](#student-registration)
  - [Grant Lifecycle](#grant-lifecycle)
  - [Applications](#applications)
  - [Evaluations](#evaluations)
  - [Disbursement](#disbursement)
  - [Read-Only Queries](#read-only-queries)
- [Error Codes](#error-codes)
- [Constants and Thresholds](#constants-and-thresholds)
- [Data Structures](#data-structures)
- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Security Considerations](#security-considerations)

---

## Overview

DeansList is a Clarity smart contract (version 1.0.0) that brings the full grant-application and scholarship-award workflow on-chain. Students self-register, approved evaluators (professors or institutions) score individual grant applications, and the contract automatically qualifies and disburses STX grants to students whose average score meets a configurable passing threshold. Every registration, score, and disbursement is recorded on-chain, providing an immutable and auditable history of academic grant distribution.

---

## Features

- **Permissioned evaluator registry** - Only the contract owner can add or remove approved evaluators, ensuring that only vetted academic institutions or professors can score applications.
- **Open student self-registration** - Any Stacks principal can register as a student, providing their name and institution.
- **Structured grant lifecycle** - Grants are created, funded with exact STX deposits, kept open for applications, and optionally closed by their creator or the contract owner.
- **One application per student per grant** - Duplicate applications are prevented at the contract level.
- **Anti-self-evaluation rule** - An evaluator cannot score an application submitted by themselves.
- **One score per evaluator per application** - Each approved evaluator may submit exactly one score (0-100) and an optional comment per application.
- **Automatic eligibility calculation** - A student qualifies once their application has received at least three evaluations with a computed average score of at least 60 out of 100.
- **Permissionless disbursement** - Any caller can trigger disbursement for an eligible application; the contract enforces all conditions.
- **STX vault per grant** - Funds are held in an isolated per-grant vault. Unspent balances on closed grants can be reclaimed by the creator or owner.
- **Full on-chain statistics** - Global counters track total students, grants disbursed, and STX awarded.

---

## Architecture

```
Contract Owner
    |
    |-- add-evaluator / remove-evaluator
    |
Evaluators (professors / institutions)
    |
    |-- create-grant
    |-- evaluate-application
    |
Students
    |
    |-- register-student
    |-- apply-for-grant
    |
Anyone
    |
    |-- disburse-grant  (permissionless once eligibility is met)
    |-- read-only queries
```

STX flow:

```
Grant Creator --[fund-grant]--> Contract Vault (per grant-id)
                                       |
                               [disburse-grant]
                                       |
                                    Student
```

---

## Contract Functions

### Admin: Evaluator Management

#### `add-evaluator`

```
(add-evaluator (evaluator principal) (name (string-ascii 64)))
```

Registers a new approved evaluator. Only the contract owner may call this function.

| Parameter   | Type                   | Description                              |
|-------------|------------------------|------------------------------------------|
| `evaluator` | `principal`            | Stacks address of the evaluator to add   |
| `name`      | `(string-ascii 64)`    | Display name (must be non-empty)         |

Returns `(ok true)` on success.

---

#### `remove-evaluator`

```
(remove-evaluator (evaluator principal))
```

Removes an existing evaluator from the approved registry. Only the contract owner may call this function.

| Parameter   | Type        | Description                                 |
|-------------|-------------|---------------------------------------------|
| `evaluator` | `principal` | Stacks address of the evaluator to remove   |

Returns `(ok true)` on success.

---

### Student Registration

#### `register-student`

```
(register-student (name (string-ascii 64)) (institution (string-ascii 64)))
```

Registers the calling principal as a student. Each principal may register only once.

| Parameter     | Type                  | Description                                      |
|---------------|-----------------------|--------------------------------------------------|
| `name`        | `(string-ascii 64)`   | Student's full name (must be non-empty)          |
| `institution` | `(string-ascii 64)`   | Name of the student's institution (non-empty)    |

Returns `(ok true)` on success.

---

### Grant Lifecycle

#### `create-grant`

```
(create-grant
  (title           (string-ascii 128))
  (description     (string-ascii 256))
  (amount          uint)
  (max-recipients  uint)
  (deadline-blocks uint))
```

Creates a new grant. The caller must be the contract owner or an approved evaluator.

| Parameter         | Type                   | Description                                                        |
|-------------------|------------------------|--------------------------------------------------------------------|
| `title`           | `(string-ascii 128)`   | Human-readable grant title (non-empty)                             |
| `description`     | `(string-ascii 256)`   | Short description of the grant                                     |
| `amount`          | `uint`                 | uSTX payout per recipient (must be greater than zero)              |
| `max-recipients`  | `uint`                 | Maximum number of students who may receive this grant              |
| `deadline-blocks` | `uint`                 | Number of Stacks blocks from now until the application deadline    |

Returns `(ok grant-id)` where `grant-id` is the newly assigned identifier.

---

#### `fund-grant`

```
(fund-grant (grant-id uint))
```

Deposits exactly `amount * max-recipients` uSTX into the grant's vault. The deposited amount must cover every potential recipient slot. Only the grant creator or contract owner may fund a grant.

| Parameter  | Type   | Description                      |
|------------|--------|----------------------------------|
| `grant-id` | `uint` | Identifier of the grant to fund  |

Returns `(ok true)` on success. The caller must hold sufficient STX.

---

#### `close-grant`

```
(close-grant (grant-id uint))
```

Marks a grant as closed, preventing new applications. Only the grant creator or contract owner may close a grant. Existing applications and pending disbursements are unaffected.

| Parameter  | Type   | Description                       |
|------------|--------|-----------------------------------|
| `grant-id` | `uint` | Identifier of the grant to close  |

Returns `(ok true)` on success.

---

### Applications

#### `apply-for-grant`

```
(apply-for-grant (grant-id uint))
```

Submits an application for the specified grant on behalf of the calling principal. The caller must be a registered student and the grant must be open and before its deadline.

| Parameter  | Type   | Description                               |
|------------|--------|-------------------------------------------|
| `grant-id` | `uint` | Identifier of the grant to apply for      |

Returns `(ok true)` on success.

---

### Evaluations

#### `evaluate-application`

```
(evaluate-application
  (grant-id uint)
  (student  principal)
  (score    uint)
  (comment  (string-ascii 256)))
```

Submits a numeric score (0-100) and an optional written comment for a student's grant application. The caller must be an approved evaluator. Each evaluator may score a given application exactly once and cannot score their own application.

| Parameter  | Type                   | Description                                                      |
|------------|------------------------|------------------------------------------------------------------|
| `grant-id` | `uint`                 | Identifier of the grant                                          |
| `student`  | `principal`            | Stacks address of the student whose application is being scored  |
| `score`    | `uint`                 | Score between 0 and 100 inclusive                                |
| `comment`  | `(string-ascii 256)`   | Free-text evaluation comment (may be an empty string)            |

Returns `(ok true)` on success. Updates the application's running total and eval count, and increments the evaluator's issued-evaluation counter.

---

### Disbursement

#### `disburse-grant`

```
(disburse-grant (grant-id uint) (student principal))
```

Transfers the grant payout from the vault to the student. This function is permissionless and may be called by anyone once the student's application meets all eligibility conditions:

1. The grant is funded.
2. The application has not already been awarded.
3. The application has received at least `MIN-EVALUATIONS` (3) individual scores.
4. The computed average score is at least `PASSING-SCORE` (60 out of 100).
5. The grant still has open recipient slots.

| Parameter  | Type        | Description                                              |
|------------|-------------|----------------------------------------------------------|
| `grant-id` | `uint`      | Identifier of the grant                                  |
| `student`  | `principal` | Stacks address of the student to receive the disbursement|

Returns `(ok true)` on success.

---

#### `reclaim-grant-funds`

```
(reclaim-grant-funds (grant-id uint))
```

Transfers any remaining vault balance back to the grant creator. The grant must be closed before funds can be reclaimed. Only the grant creator or contract owner may call this function.

| Parameter  | Type   | Description                                |
|------------|--------|--------------------------------------------|
| `grant-id` | `uint` | Identifier of the grant to reclaim funds from |

Returns `(ok true)` on success.

---

### Read-Only Queries

All read-only functions are free to call and do not require a transaction.

#### `get-student`

```
(get-student (student principal))
```

Returns the full student record for a given principal, or `none` if not registered.

---

#### `get-evaluator`

```
(get-evaluator (evaluator principal))
```

Returns the evaluator record for a given principal, or `none` if not an approved evaluator.

---

#### `get-grant`

```
(get-grant (grant-id uint))
```

Returns the grant definition for the given ID, or `none` if the grant does not exist.

---

#### `get-grant-vault-balance`

```
(get-grant-vault-balance (grant-id uint))
```

Returns `(ok balance)` with the current uSTX balance held in the specified grant's vault, or `ERR-GRANT-NOT-FOUND` if the grant does not exist.

---

#### `get-application`

```
(get-application (grant-id uint) (student principal))
```

Returns the application record for a specific (grant, student) pair, or `none` if no application exists.

---

#### `get-evaluation`

```
(get-evaluation (grant-id uint) (student principal) (evaluator principal))
```

Returns the individual evaluation record for a specific (grant, student, evaluator) triple, or `none` if no evaluation has been submitted.

---

#### `get-application-average-score`

```
(get-application-average-score (grant-id uint) (student principal))
```

Returns `(ok average-score)` for the specified application, or `ERR-NOT-APPLIED` if no application exists. The average is computed as `total-score / eval-count` using integer division.

---

#### `get-student-global-average`

```
(get-student-global-average (student principal))
```

Returns `(ok global-average)` representing the student's cumulative average across all evaluations received on all grant applications, or `ERR-NOT-REGISTERED` if the student is not registered.

---

#### `is-application-eligible`

```
(is-application-eligible (grant-id uint) (student principal))
```

Returns `(ok true)` if the application currently meets all disbursement criteria (minimum evaluations, passing average score, and not yet awarded), `(ok false)` if it does not, or `ERR-NOT-APPLIED` if no application exists.

---

#### `get-contract-stats`

```
(get-contract-stats)
```

Returns a tuple with the following global counters:

| Field                    | Description                                        |
|--------------------------|----------------------------------------------------|
| `total-students`         | Total number of registered students                |
| `total-grants-disbursed` | Total number of individual grant disbursements     |
| `total-stx-awarded`      | Total uSTX paid out across all disbursements       |
| `next-grant-id`          | The ID that will be assigned to the next new grant |

---

#### `get-constants`

```
(get-constants)
```

Returns a tuple describing the evaluation thresholds used by the contract:

| Field             | Value | Description                                    |
|-------------------|-------|------------------------------------------------|
| `min-evaluations` | 3     | Minimum number of evaluations before disbursement |
| `passing-score`   | 60    | Minimum average score (out of 100) to qualify  |
| `max-score`       | 100   | Maximum allowed individual evaluation score    |
| `min-score`       | 0     | Minimum allowed individual evaluation score    |

---

## Error Codes

| Constant                | Code  | Description                                                         |
|-------------------------|-------|---------------------------------------------------------------------|
| `ERR-NOT-AUTHORIZED`    | u100  | Caller lacks permission for the requested operation                 |
| `ERR-ALREADY-REGISTERED`| u101  | Principal has already registered as a student                       |
| `ERR-NOT-REGISTERED`    | u102  | Principal is not a registered student                               |
| `ERR-INVALID-SCORE`     | u103  | Score is outside the allowed range (0-100)                          |
| `ERR-INVALID-AMOUNT`    | u104  | Amount is zero or otherwise invalid                                 |
| `ERR-GRANT-NOT-FOUND`   | u105  | No grant exists for the given ID                                    |
| `ERR-ALREADY-APPLIED`   | u106  | Student has already applied for this grant                          |
| `ERR-NOT-APPLIED`       | u107  | No application exists for the given (grant, student) pair           |
| `ERR-GRANT-CLOSED`      | u108  | Grant is closed or past its deadline                                |
| `ERR-GRANT-ACTIVE`      | u109  | Grant is still open (e.g. cannot reclaim from an open grant)        |
| `ERR-INSUFFICIENT-FUNDS`| u110  | Vault balance is insufficient or grant is not funded                |
| `ERR-ALREADY-EVALUATED` | u111  | Evaluator has already scored this application                       |
| `ERR-ALREADY-EVALUATOR` | u113  | Principal is already a registered evaluator                         |
| `ERR-NOT-EVALUATOR`     | u114  | Caller is not a registered evaluator                                |
| `ERR-SELF-EVALUATE`     | u115  | Evaluator attempted to score their own application                  |
| `ERR-ALREADY-DISBURSED` | u116  | Grant has already been disbursed for this application               |
| `ERR-THRESHOLD-NOT-MET` | u117  | Application does not meet evaluation count or score requirements    |
| `ERR-INVALID-PARAM`     | u118  | A required string parameter is empty or a numeric parameter is zero |

---

## Constants and Thresholds

| Constant          | Value | Description                                                  |
|-------------------|-------|--------------------------------------------------------------|
| `MIN-SCORE`       | 0     | Minimum score an evaluator may assign                        |
| `MAX-SCORE`       | 100   | Maximum score an evaluator may assign                        |
| `MIN-EVALUATIONS` | 3     | Minimum number of evaluations required before disbursement   |
| `PASSING-SCORE`   | 60    | Minimum average score (integer division) required for payout |

`CONTRACT-OWNER` is captured at deploy time as the `tx-sender` of the deploying transaction.

---

## Data Structures

### `students` map

Key: `{ student: principal }`

| Field          | Type                  | Description                                       |
|----------------|-----------------------|---------------------------------------------------|
| `name`         | `(string-ascii 64)`   | Student display name                              |
| `institution`  | `(string-ascii 64)`   | Enrolling institution                             |
| `enrolled-at`  | `uint`                | Block height at registration                      |
| `total-score`  | `uint`                | Cumulative sum of all scores received             |
| `eval-count`   | `uint`                | Total number of evaluations received              |
| `grants-won`   | `uint`                | Number of grants successfully awarded             |
| `stx-received` | `uint`                | Total uSTX received from grant disbursements      |

---

### `evaluators` map

Key: `{ evaluator: principal }`

| Field        | Type                  | Description                              |
|--------------|-----------------------|------------------------------------------|
| `name`       | `(string-ascii 64)`   | Evaluator display name                   |
| `added-at`   | `uint`                | Block height when the evaluator was added|
| `eval-count` | `uint`                | Total evaluations this evaluator has issued |

---

### `grants` map

Key: `{ grant-id: uint }`

| Field                | Type                   | Description                                          |
|----------------------|------------------------|------------------------------------------------------|
| `title`              | `(string-ascii 128)`   | Grant title                                          |
| `description`        | `(string-ascii 256)`   | Grant description                                    |
| `amount`             | `uint`                 | uSTX paid per recipient                              |
| `max-recipients`     | `uint`                 | Maximum number of recipients                         |
| `recipients-awarded` | `uint`                 | Number of recipients already paid                    |
| `creator`            | `principal`            | Principal who created the grant                      |
| `created-at`         | `uint`                 | Block height of creation                             |
| `deadline`           | `uint`                 | Block height after which applications are rejected   |
| `is-open`            | `bool`                 | Whether the grant is accepting applications          |
| `is-funded`          | `bool`                 | Whether the full STX deposit has been made           |

---

### `grant-applications` map

Key: `{ grant-id: uint, student: principal }`

| Field         | Type   | Description                                     |
|---------------|--------|-------------------------------------------------|
| `applied-at`  | `uint` | Block height when application was submitted     |
| `total-score` | `uint` | Running sum of scores from all evaluators       |
| `eval-count`  | `uint` | Number of evaluations received                  |
| `is-awarded`  | `bool` | Whether the grant has been disbursed            |
| `awarded-at`  | `uint` | Block height of disbursement (0 if not awarded) |

---

### `application-evaluations` map

Key: `{ grant-id: uint, student: principal, evaluator: principal }`

| Field          | Type                  | Description                               |
|----------------|-----------------------|-------------------------------------------|
| `score`        | `uint`                | Score assigned (0-100)                    |
| `comment`      | `(string-ascii 256)`  | Written evaluation comment                |
| `evaluated-at` | `uint`                | Block height when the evaluation was made |

---

### `grant-vault` map

Key: `{ grant-id: uint }`

| Field     | Type   | Description                                |
|-----------|--------|--------------------------------------------|
| `balance` | `uint` | Current uSTX balance held for this grant   |

---

## Prerequisites

- [Node.js](https://nodejs.org/) v18 or later
- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- A Stacks wallet (for testnet/mainnet deployment)
- [Stacks CLI](https://github.com/hirosystems/stacks.js) (optional, for deployment scripting)

Install Clarinet via Homebrew:

```sh
brew install clarinet
```

Or download the latest binary release from the [Clarinet releases page](https://github.com/hirosystems/clarinet/releases) and place it on your `PATH`.

Verify the installation:

```sh
clarinet --version
```

---

## Installation

1. Clone the repository:

```sh
git clone https://github.com/your-org/deans-list.git
cd deans-list
```

2. Initialize the Clarinet project if not already present:

```sh
clarinet new deans-list
cd deans-list
```

3. Place the contract source file:

```sh
cp path/to/deans-list.clar contracts/deans-list.clar
```

4. Register the contract in `Clarinet.toml`:

```toml
[contracts.deans-list]
path = "contracts/deans-list.clar"
clarity_version = 2
epoch = "2.5"
```

5. Check the contract for errors:

```sh
clarinet check
```

A clean check produces no error output.

---

## Running Tests

Write unit tests in the `tests/` directory using Vitest and the `@hirosystems/clarinet-sdk`. A minimal test layout:

```
tests/
  deans-list.test.ts
```

Install test dependencies:

```sh
npm install
```

Run the full test suite:

```sh
clarinet test
```

For watch mode during development:

```sh
clarinet test --watch
```

Launch the Clarinet console for interactive REPL-style exploration:

```sh
clarinet console
```

Example console session:

```
>> (contract-call? .deans-list register-student "Alice Smith" "State University")
(ok true)
>> (contract-call? .deans-list get-student tx-sender)
(some { name: "Alice Smith", institution: "State University", ... })
```

---

## Deployment

### Testnet

1. Configure your deployer account. Add your mnemonic to `settings/Testnet.toml`:

```toml
[network]
name = "testnet"

[accounts.deployer]
mnemonic = "your twenty four word mnemonic phrase goes here ..."
```

2. Ensure the deployer address holds enough STX to cover deployment fees. Use the [Stacks testnet faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet) to request funds.

3. Deploy with Clarinet:

```sh
clarinet deployments apply --mainnet=false
```

Or generate a deployment plan first and review it:

```sh
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

4. After deployment, note the contract identifier (e.g. `ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM.deans-list`) shown in the output.

### Mainnet

1. Populate `settings/Mainnet.toml` with your mainnet deployer mnemonic. Handle this file with care and never commit it to version control.

2. Verify the contract one final time:

```sh
clarinet check
```

3. Generate and review the deployment plan:

```sh
clarinet deployments generate --mainnet
```

4. Apply the deployment:

```sh
clarinet deployments apply --mainnet
```

5. Confirm the contract on the [Stacks Explorer](https://explorer.hiro.so/).

### Post-Deployment Setup

After deploying, the contract owner should complete initial configuration:

1. Add at least one evaluator:

```sh
# via Stacks CLI or a front-end integration
contract-call deans-list add-evaluator <evaluator-principal> "Professor Jane Doe"
```

2. Create the first grant:

```sh
contract-call deans-list create-grant \
  "Fall 2026 Merit Scholarship" \
  "Awarded to students demonstrating outstanding academic performance." \
  1000000 \
  10 \
  4320
# amount = 1 STX (in uSTX), max-recipients = 10, deadline = ~30 days at ~144 blocks/day
```

3. Fund the grant (requires 10,000,000 uSTX in the deployer wallet):

```sh
contract-call deans-list fund-grant 1
```

---

## Security Considerations

- **Contract owner is immutable.** `CONTRACT-OWNER` is set once at deploy time using `tx-sender`. There is no ownership transfer mechanism. Ensure the deploying key is kept secure and backed up.
- **Integer arithmetic.** All arithmetic uses Clarity's built-in safe unsigned integer operations. Division by zero is guarded in `compute-average` by checking for a zero count before dividing.
- **Vault isolation.** Each grant's STX is tracked in a per-grant vault map. Cross-grant fund contamination is not possible.
- **Permissionless disbursement.** The `disburse-grant` function enforces all eligibility checks on-chain and can be called by any principal. This eliminates reliance on the contract owner to trigger payouts and reduces censorship risk.
- **No upgrade mechanism.** The contract is immutable once deployed. Any parameter changes (thresholds, score bounds) require redeployment. Plan threshold values carefully before going to mainnet.
- **Deadline enforcement.** Application deadlines are measured in Stacks block heights, not wall-clock time. Block times average approximately 10 minutes but can vary. Size deadlines accordingly.
- **Large vault deposits.** Funding a grant transfers `amount * max-recipients` uSTX in a single transaction. Confirm the required amount via `get-grant` before calling `fund-grant` to avoid unexpected failures.