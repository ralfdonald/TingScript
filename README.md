# TingScript

Bash script for filling the TING pen with audio books under Linux, which have to be downloaded

## Requirements

- TING pen with USB cable
- bash 4.4 or newer. You can also start the script with `sh` or `zsh`; it then re-runs itself with bash.
- GNU wget, coreutils, grep and util-linux (`findmnt`). They are preinstalled on almost every Linux distribution.

## Installation

1. Open a terminal
2. Go to the directory where you want to install the script
3. Clone the repository:
   ```bash
    git clone https://github.com/ralfdonald/TingScript.git
   ```

## Usage

1. The script downloads "missing" books, i.e. books that the TING pen has "seen" but which are currently not stored on the pen. Therefore, turn on the pen and
use it to touch the activation icons of all the books that you want to download.
2. Connect the TING pen to your computer using the USB cable
3. Execute the script:
   ```bash
    ./linux.sh
   ```

    The script looks for a mounted file system with the label `TING` or a
    mount point ending in `/TING`. If that fails, or if several pens are
    connected, pass the mount point as a parameter:
   ```bash
   ./linux.sh path/to/the/mount/point
   ```

    The path that you pass should be the folder that contains the `$ting`
    folder. The `$ting` folder itself works too. Run the script; do not
    `source` it.
4. When the script says it is finished, eject the pen safely before you
 unplug it.

### Result and exit codes

Only books whose files were downloaded completely and passed the MD5 check
are removed from `TBD.TXT`. Failed books stay in the list, so you can simply
run the script again. Lines that are not a book ID are reported and dropped
when the list is rewritten.


| Exit code | Meaning                                             |
| --------- | --------------------------------------------------- |
| 0         | All books downloaded, or nothing to do              |
| 1         | Usage or environment error; `TBD.TXT` is unchanged  |
| 2         | At least one book failed; its ID stays in `TBD.TXT` |


### Security note

The download server is reached over unencrypted HTTP; it did not answer on
HTTPS (as of December 2026). The script checks every book file against the
MD5 checksum from the book description. This catches transfer errors and
incomplete downloads, but not an attacker who can modify your network
traffic, because the checksums arrive over the same connection. If the files
become available from another address, for example over HTTPS, run the script
with `TING_BASE_URL=https://example.org/book-files ./linux.sh`.

## Attention

The TING pen is not supported anymore.
Thus, a project named [https://www.ting-el-tangel.de\[Tingel](https://www.ting-el-tangel.de[Tingel) Tangel\] has formed to conserve the old books and provide them for download.
The download script has thus been updated accordingly.

## Development

The tests need neither a pen nor a network connection; `wget` and `findmnt`
are simulated:

```bash
tests/run_tests.sh        # via the shebang
tests/run_tests.sh sh     # also: bash, zsh
```

The CI also runs ShellCheck.

## Contributors

- Ralf Meyer [https://github.com/ralfdonald](https://github.com/ralfdonald)
- Bernd Wurst [https://github.com/bwurst](https://github.com/bwurst)
- Stefan Dangl [https://github.com/stangls](https://github.com/stangls)
- frog23 [https://github.com/frog23](https://github.com/frog23)
- Florian Brucker [https://github.com/torfsen](https://github.com/torfsen)
- Mimi [https://github.com/michix](https://github.com/michix)