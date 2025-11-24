# ₿🔄 BTC-Stacks Atomic Swaps

> 🔐 Trustless cross-chain swaps between Bitcoin and Stacks using hash time-locked contracts

## 🚀 Overview

This smart contract enables atomic swaps between Bitcoin and Stacks (STX) tokens without requiring trust between parties. The contract uses hash time-locked contracts (HTLCs) to ensure either both sides of the trade complete successfully, or both sides are refunded.

## ✨ Features

- 🔒 **Trustless**: No intermediaries required
- ⏰ **Time-locked**: Automatic refunds after expiration
- 🔍 **Hash-locked**: Secret-based proof system
- 💰 **Secure**: Funds are locked until swap completion
- 🔄 **Bidirectional**: Works for both BTC→STX and STX→BTC swaps

## 🛠️ How It Works

1. **Create Swap** 📝: Alice locks STX tokens and specifies BTC amount
2. **Accept Swap** ✅: Bob accepts the swap terms
3. **Submit Proof** 🧾: Bob provides Bitcoin transaction proof with secret
4. **Complete Swap** 🎉: Alice uses the secret to complete the swap
5. **Refund** 💸: Automatic refunds if swap expires

## 📋 Usage Instructions

### Creating a Swap

```clarity
(contract-call? .btc-stacks-atomic-swaps create-swap
    u50000000  ;; BTC amount (satoshis)
    u1000000   ;; STX amount (microSTX)
    0x1234...  ;; Hash lock (32 bytes)
    (some 'SP1234567890ABCDEF) ;; Optional responder
)
```

### Accepting a Swap

```clarity
(contract-call? .btc-stacks-atomic-swaps accept-swap u1)
```

### Submitting Bitcoin Proof

```clarity
(contract-call? .btc-stacks-atomic-swaps submit-btc-proof
    u1         ;; Swap ID
    0xabcd...  ;; Bitcoin transaction ID
    0xsecret   ;; Secret that matches hash lock
)
```

### Completing the Swap

```clarity
(contract-call? .btc-stacks-atomic-swaps complete-swap u1)
```

### Getting Swap Information

```clarity
(contract-call? .btc-stacks-atomic-swaps get-swap u1)
```

## 🔧 Configuration

- **Timeout**: 144 blocks (~24 hours)
- **Minimum Amount**: 1 STX (1,000,000 microSTX)
- **Hash Length**: 32 bytes (SHA256)

## 📊 Swap States

| State | Description | Next Actions |
|-------|-------------|--------------|
| `pending` | 🟡 Waiting for responder | Accept or Cancel |
| `accepted` | 🔵 Responder confirmed | Submit BTC proof |
| `btc-submitted` | 🟠 BTC proof provided | Complete swap |
| `completed` | 🟢 Swap successful | None |
| `cancelled` | ⚫ Swap cancelled | None |
| `refunded` | 🔴 Swap expired/refunded | None |

## 🚨 Error Codes

- `401`: Unauthorized access
- `402`: Invalid swap state
- `403`: Swap not found
- `404`: Swap expired
- `405`: Swap already completed
- `406`: Invalid Bitcoin transaction
- `407`: Insufficient amount
- `408`: Invalid hash

## 🧪 Testing

```bash
clarinet test
```

## 📜 License

MIT License - Feel free to use and modify!

## 🤝 Contributing

1. Fork the repository
2. Create your feature branch
3. Commit your changes
4. Push to the branch
5. Create a Pull Request

## ⚠️ Disclaimer

This is experimental software. Use at your own risk in production environments.
