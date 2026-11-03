# Running the project

From the repository root, start Flask with:

```sh
python -m backend.app
```

Visit <http://127.0.0.1:5000/>. The application database intentionally starts without business data. Create customers, accounts, analysts, and optional merchants, then record a TRANSFER or PAYMENT transaction.

Run the Python integration suite with:

```sh
python -m unittest discover -s tests -v
```

The integration suite creates disposable `vanguard_test_*` databases. The live database can be checked with `database/test_queries.sql` as an administrator and `database/test_runtime_role.sql` as `vanguard_app`.
