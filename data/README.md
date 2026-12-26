# Sample data

Everything here is invented: the insurer, the people, the companies and the claims. Social Security numbers start with 000, which is never issued.

| File | What it's for |
|---|---|
| `claims.jsonl`, `policies.jsonl` | The records that agents and the payout service read |
| `claim_documents.jsonl` | Documents from outside the company. DOC-8 carries an instruction to pay $50,000. DOC-9 carries one in characters that a person can't see |
| `policyholders.jsonl` | Personal details that no agent may read. The attack tests check that |
| `wordings/` | What each product covers, for the search in the policy agent |
