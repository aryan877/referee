export const refereeLensAbi = [
  {
    "type": "constructor",
    "inputs": [
      {
        "name": "hook_",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "nonpayable"
  },
  {
    "type": "function",
    "name": "anchor",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      }
    ],
    "outputs": [
      {
        "name": "olderCum",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "olderTime",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "newerCum",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "newerTime",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "card",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "internalType": "address"
      },
      {
        "name": "n",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "x",
        "type": "tuple",
        "internalType": "struct RefereeLens.Card",
        "components": [
          {
            "name": "start",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "end",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "horizon",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "verdict",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "flags",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "twinShare",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "markTick",
            "type": "int24",
            "internalType": "int24"
          },
          {
            "name": "tickAtH",
            "type": "int24",
            "internalType": "int24"
          },
          {
            "name": "seat",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "lapseDelay",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "trade",
            "type": "int256",
            "internalType": "int256"
          },
          {
            "name": "cons",
            "type": "int256",
            "internalType": "int256"
          },
          {
            "name": "realValue",
            "type": "uint256",
            "internalType": "uint256"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "cards",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "internalType": "address"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "config",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      }
    ],
    "outputs": [
      {
        "name": "horizon",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "markWindow",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "vault",
        "type": "address",
        "internalType": "address"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "excludedFees",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "f0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "f1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "header",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      }
    ],
    "outputs": [
      {
        "name": "x",
        "type": "tuple",
        "internalType": "struct RefereeLens.Header",
        "components": [
          {
            "name": "obsTime",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "tickCum",
            "type": "int256",
            "internalType": "int256"
          },
          {
            "name": "obsTick",
            "type": "int256",
            "internalType": "int256"
          },
          {
            "name": "nextEvent",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "racing",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "ringIdx",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "open",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "observedBlock",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "lapseArmed",
            "type": "bool",
            "internalType": "bool"
          },
          {
            "name": "lapseBlock",
            "type": "uint256",
            "internalType": "uint256"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "hook",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "address",
        "internalType": "contract IExtsload"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "latches",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "cumMarkStart",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "cumEnd",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "cumLongStart",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "tickAtH",
        "type": "int24",
        "internalType": "int24"
      },
      {
        "name": "realLiquidity",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "cumShortStart",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "leftOutCredit",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "t0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "t1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "maxSwapOverhead",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "pure"
  },
  {
    "type": "function",
    "name": "poolOf",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "internalType": "address"
      }
    ],
    "outputs": [
      {
        "name": "",
        "type": "bytes32",
        "internalType": "PoolId"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "race",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "x",
        "type": "tuple",
        "internalType": "struct RefereeLens.Race",
        "components": [
          {
            "name": "start",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "end",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "markStart",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "flags",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "nTwin",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "twinTicks",
            "type": "int24[4]",
            "internalType": "int24[4]"
          },
          {
            "name": "twinL",
            "type": "uint256[2]",
            "internalType": "uint256[2]"
          },
          {
            "name": "valueOpen",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "twinShare",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "centre",
            "type": "int24",
            "internalType": "int24"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "realFees",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "f0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "f1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "ringAt",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "idx",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "blockNumber",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "sqrtPriceX96",
        "type": "uint160",
        "internalType": "uint160"
      },
      {
        "name": "time",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "tick",
        "type": "int24",
        "internalType": "int24"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "seat",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "x",
        "type": "tuple",
        "internalType": "struct RefereeLens.Seat",
        "components": [
          {
            "name": "owner",
            "type": "address",
            "internalType": "address"
          },
          {
            "name": "nPos",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "kept",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "enrolBlock",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "heldSince",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "lastTouchBlock",
            "type": "uint256",
            "internalType": "uint256"
          },
          {
            "name": "ticks",
            "type": "int24[4]",
            "internalType": "int24[4]"
          },
          {
            "name": "liquidity",
            "type": "uint256[2]",
            "internalType": "uint256[2]"
          },
          {
            "name": "viaPositionManager",
            "type": "bool",
            "internalType": "bool"
          }
        ]
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "series",
    "inputs": [
      {
        "name": "owner",
        "type": "address",
        "internalType": "address"
      }
    ],
    "outputs": [
      {
        "name": "cum",
        "type": "int256",
        "internalType": "int256"
      },
      {
        "name": "mark",
        "type": "int256",
        "internalType": "int256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "tailTickOverhead",
    "inputs": [],
    "outputs": [
      {
        "name": "",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "pure"
  },
  {
    "type": "function",
    "name": "twinCons",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "c0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "c1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  },
  {
    "type": "function",
    "name": "twinTrade",
    "inputs": [
      {
        "name": "id",
        "type": "bytes32",
        "internalType": "PoolId"
      },
      {
        "name": "index",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "outputs": [
      {
        "name": "t0",
        "type": "uint256",
        "internalType": "uint256"
      },
      {
        "name": "t1",
        "type": "uint256",
        "internalType": "uint256"
      }
    ],
    "stateMutability": "view"
  }
] as const;
