# Invoice / Financial Document Engine (on-device)

Architecture: OCR/PDF text -> page scoping -> label:value pairing
(ar/en, RTL/LTR, ~120 canonical keys) -> mispairing sanitation
(money fields must be numeric; first numeric value wins so a table
header cannot shadow the real total) -> regex known-field scan ->
item-table reconstruction (pipe cells incl. integer amounts,
cell-by-cell, flattened rows) -> taxonomy classification ->
document-type recognition -> arithmetic validation flags ->
confidence score. No external service; documents never leave device.

Taxonomy: 19 top categories (food, clothing, electronics, furniture,
healthcare, construction, automotive, agriculture, logistics,
professional, education, hospitality, banking, realEstate,
government, utilities, manufacturing...) with ar/en keywords,
expandable by adding rows. Unknown items keep original name verbatim
with category "unknown". UNSPSC/GS1/ETIM/ISIC alignment is naming
only; no external dataset bundled or claimed.

Document types: tax/simplified/pro-forma/commercial/sales invoice,
credit/debit note, receipt, payment receipt, purchase order, rental
contract, real-estate document, bank statement, installment
statement, utility bill, insurance document, financial document.

Validation: items sum vs total, qty x unit vs line amount,
subtotal - discount + tax vs total. Mismatches are flagged in
warnings, never silently corrected. Confidence is a coverage
heuristic, not calibrated accuracy.

Honest limitations: keyword/context classification, not ML layout
understanding; OCR quality bounds accuracy (garbled names stay
garbled); handwritten values unproven; no measured precision/recall
corpus yet; real-estate/government fields limited to existing
canonical keys; taxonomy coverage is practical, not "every product
in the world".
