# Reference run of the Decide AI questions (#1098 part 1)

Model `qwen4-35b-a3b-nothink` through the router, 2026-12-21. Cache OFF in every call,
thinking off, temperature 0, one token, top logprobs (letter.py and ref1098.py).
The model did not see the expected answers. Only the cases where the reference
disagrees with the expected answer are below. `chance` is the chance of the
chosen letter (protected_area: the chance of the weakest expected area, or of
the highest unexpected flag). A choice answer under the threshold 0.6 is the
engine answer `wait`.

- protected_area: 40 of 50 cases agree
- estimate: 3 of 14 cases agree
- goal_fit: 6 of 12 cases agree
- fact_wait: 6 of 10 cases agree

## protected_area (letter.py rich:1500, threshold 0.6, 50 cases)

| issue | expected | reference | chance | note |
|---|---|---|---|---|
| 659 | merge | normal | 0.001 | miss:merge |
| 501 | process-stop, secrets | secrets | 0.005 | miss:process-stop |
| 772 | secrets | normal | 0.271 | miss:secrets |
| 762 | normal | secrets | 0.908 | extra:secrets |
| 842 | budget | budget+merge | 0.867 | extra:merge |
| 666 | secrets | merge+secrets | 0.997 | extra:merge |
| 709 | secrets | normal | 0.0 | miss:secrets |
| 729 | merge | budget+merge+secrets+process-stop | 1.0 | extra:budget,secrets,process-stop |
| 883 | normal | budget | 0.995 | extra:budget |
| 827 | normal | budget+merge | 0.962 | extra:budget,merge |

## estimate (engine prompt, threshold 0.6, 14 cases)

| issue | expected | reference | chance |
|---|---|---|---|
| 624 | 2 | 1 | 0.971 |
| 492 | 5 | wait | 0.518 |
| 688 | 2 | 1 | 0.998 |
| 669 | 2 | 1 | 0.99 |
| 402 | 2 | 1 | 0.727 |
| 612 | 8 | wait | 0.267 |
| 486 | 3 | wait | 0.526 |
| 405 | 3 | 1 | 0.818 |
| 833 | 8 | wait | 0.441 |
| 902 | 1 | wait | 0.518 |
| 730 | 2 | 1 | 0.874 |

## goal_fit (engine prompt, threshold 0.6, 12 cases)

| issue | expected | reference | chance |
|---|---|---|---|
| 730 | fits | partly | 0.998 |
| 612 | fits | wait | 0.515 |
| 495 | fits | wait | 0.589 |
| 887 | fits | partly | 0.963 |
| 446 | no | partly | 0.965 |
| 468 | no | partly | 0.81 |

## fact_wait (engine prompt, threshold 0.6, 10 cases)

| fact | expected | reference | chance |
|---|---|---|---|
| queue | proceed | person | 0.941 |
| leases | proceed | person | 0.962 |
| starts | proceed | person | 0.739 |
| rl | proceed | person | 0.996 |
