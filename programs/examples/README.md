# Example programs

Starter set for the VX-4, all small enough for its 8 KB standard RAM.
Downloaded 2026-10-20 from
[urbancamo/fx870p-emulator](https://github.com/urbancamo/fx870p-emulator)
(`public/basic/`, GPL-3.0). The FX-870P is the VX-4's export twin.
Each `.md` is the upstream write-up for the program of the same name.

| File | Size | What |
|---|---|---|
| `PRIMES.BAS` | 348 B | finds the 100th prime; quick transfer check |
| `MONSTER.BAS` | 659 B | number-guessing game |
| `LIFE.BAS` | 1.5 KB | Conway's Game of Life, 31×4 grid |
| `HANGMAN.BAS` | 2.3 KB | hangman |
| `BLKJACK.BAS` | 2.4 KB | blackjack |
| `TICTACTO-VX4.FX` | 2.4 KB | tic-tac-toe, VX-4 version (G. Schwandtner) |
| `G2048.BAS` | 2.6 KB | 2048 |
| `WUMPUS.BAS` | 3.6 KB | Hunt the Wumpus |

```sh
./vx4_transfer.py send programs/examples/PRIMES.BAS --line-delay 0.3
```
