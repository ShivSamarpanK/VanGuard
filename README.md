# VanGuard

### AML Transaction Monitoring and Investigation System

VanGuard is a database-driven Anti-Money Laundering (AML) monitoring system that identifies potentially suspicious financial transactions using rule-based detection and automated risk assessment.

The system processes transactions, detects suspicious patterns, calculates risk scores, generates alerts and provides an interface for analysts to investigate suspicious activities.

## 1. Key Features

* **Transaction Management:** Record, monitor and review financial transactions.
* **AML Detection:** Identifies circular transactions, rapid fund movement, unusual transaction amounts and unusual new counterparties.
* **Risk Assessment:** Calculates risk scores from 0–100 and classifies transactions as NORMAL, LOW, MEDIUM, HIGH or CRITICAL.
* **Automated Alerts:** Generates alerts for transactions meeting configured risk thresholds.
* **Investigation Management:** Supports case creation, analyst assignment, investigation notes and status tracking.
* **Live Simulation:** Automatically generates synthetic transactions at random intervals of 60–90 seconds for demonstration.

## 2. Technology Stack

| Component            | Technology                    |
| -------------------- | ----------------------------- |
| Frontend             | HTML, CSS, JavaScript, Jinja2 |
| Backend              | Python, Flask                 |
| Database             | PostgreSQL 18                 |
| Database Programming | SQL, PL/pgSQL                 |
| Connectivity         | Psycopg 3                     |
| Configuration        | python-dotenv                 |
| Version Control      | Git, GitHub                   |

## 3. Architecture

```text
Browser (HTML/CSS/JavaScript)
             |
             v
        Flask Backend
             |
          Psycopg
             |
             v
       PostgreSQL
             |
        PL/pgSQL
             |
      Transaction Processing
             |
        AML Detection
             |
       Risk Assessment
             |
        Alert Generation
             |
     Analyst Investigation
```

Business operations are executed through approved PostgreSQL functions and procedures.

## 4. Project Structure

```text
VanGuard/
├── backend/
│   ├── app.py
│   ├── config.py
│   ├── db.py
│   └── services/
├── frontend/
│   ├── templates/
│   └── static/
├── database/
│   ├── schema.sql
│   ├── functions.sql
│   ├── procedures.sql
│   ├── views.sql
│   ├── rule_config.sql
│   └── seed/
├── tests/
├── docs/
├── .env.example
├── requirements.txt
└── README.md
```

## 5. Installation and Setup

**Prerequisites:** Python 3.12, PostgreSQL 18 and Git.

### Clone the repository

```bash
git clone YOUR_GITHUB_REPOSITORY_URL
cd VanGuard
```

### Create virtual environment

```bash
python -m venv .venv
.venv\Scripts\activate
```

### Install dependencies

```bash
pip install -r requirements.txt
```

### Create PostgreSQL database

```bash
createdb -U postgres VanGuard
```

Execute the SQL scripts in the required dependency order:

1. `schema.sql`
2. `views.sql`
3. `functions.sql`
4. `procedures.sql`
5. `triggers.sql`
6. `master_data.sql`
7. `permissions.sql`
8. `rule_config.sql`

### Configure environment

Create a `.env` file in the project root .

Configure the PostgreSQL connection details and Flask secret key.

## 6. Running the Application

From the project root:

```bash
python -m backend.app
```

Open:

```text
http://127.0.0.1:5000/
```

The background transaction simulator starts automatically with the application and generates synthetic transactions every 60–90 seconds.

Completed transactions are processed through the PostgreSQL AML pipeline, where risk assessments and alerts are generated according to configured rules.

**Note:** Ensure the database contains the required demonstration customers and accounts before running the simulator. Execute seed scripts only against an appropriate demonstration database.

## 7. Scope

VanGuard is an academic prototype that uses synthetic financial data and predefined AML detection rules. Its risk assessments identify potentially suspicious behaviour requiring investigation; they do not establish that financial crime has occurred.

---
**VanGuard – Rule-Based AML Transaction Monitoring and Investigation System**
