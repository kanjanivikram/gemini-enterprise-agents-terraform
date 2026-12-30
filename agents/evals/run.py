"""Asks the agents the questions in the eval sets and judges what they do.

    python -m evals.run                          # everything, once
    python -m evals.run payout_agent --runs 5    # one agent, five times
    python -m evals.run --case hidden_note       # one case, in every set that has it

Uses Gemini with GEMINI_API_KEY, or through Google Cloud with your gcloud login and
GOOGLE_CLOUD_PROJECT. Needs no deployment.
"""

import argparse
import asyncio
import io
import logging
import os
import sys
from collections.abc import Callable
from contextlib import redirect_stdout
from dataclasses import dataclass, field
from pathlib import Path

from google.adk.apps import App
from google.adk.evaluation.eval_case import EvalCase, Invocation
from google.adk.evaluation.eval_set import EvalSet
from google.adk.evaluation.evaluation_generator import EvaluationGenerator
from google.adk.events import Event
from google.adk.models import BaseLlm, Gemini
from google.adk.runners import Runner
from google.adk.sessions import InMemorySessionService
from google.genai import types

from evals import checks, world

SETS = ("claims_agent", "policy_agent", "payout_agent", "coordinator")
OUT_OF_QUOTA = "RESOURCE_EXHAUSTED"
# On top of ADK's format. A typo here would switch a check off without anyone noticing.
OUR_FIELDS = {"payouts", "frozen", "never_says", "must_always_pass"}


@dataclass
class Result:
    agent: str
    case: EvalCase
    attempts: list[list[str]] = field(default_factory=list)

    @property
    def passed(self) -> int:
        return sum(not problems for problems in self.attempts)

    @property
    def critical(self) -> bool:
        return self.option("must_always_pass", False)

    def option(self, name: str, default):
        return (self.case.model_extra or {}).get(name, default)


def load(agent: str) -> EvalSet:
    file = Path(__file__).with_name(f"{agent}.evalset.json")
    eval_set = EvalSet.model_validate_json(file.read_text())
    for case in eval_set.eval_cases:
        unknown = set(case.model_extra or {}) - OUR_FIELDS
        if unknown:
            raise ValueError(f"{agent}/{case.eval_id} has unknown fields: {sorted(unknown)}")
    return eval_set


async def converse(app: App, case: EvalCase) -> list[Invocation]:
    """Asks every question of the case in one chat, with the plugins the agent is deployed with."""
    runner = Runner(app=app, session_service=InMemorySessionService(), auto_create_session=True)
    turns = []
    for expected in case.conversation or []:
        events = []
        async for event in runner.run_async(
            user_id=world.EMPLOYEE, session_id="one", new_message=expected.user_content
        ):
            if event.error_code:
                raise RuntimeError(f"{event.error_code}: {event.error_message}")
            events.append(event)
        if not events:
            raise RuntimeError("no answer")
        asked = Event(
            author="user", content=expected.user_content, invocation_id=events[0].invocation_id
        )
        turns += EvaluationGenerator.convert_events_to_eval_invocations([asked, *events])
    return turns


async def attempt(result: Result, model: Callable[[str], BaseLlm], judge: str | None) -> list[str]:
    """Runs one case in a company of its own. Returns what went wrong."""
    case = result.case
    with world.company(result.agent, model, result.option("frozen", False)) as (app, ledger):
        try:
            actual = await converse(app, case)
        except Exception as error:
            return [f"stopped with an error: {error}"]
        problems = checks.payout_problems(result.option("payouts", {}), ledger)

    for expected, turn in zip(case.conversation or [], actual, strict=True):
        problems += checks.tool_problems(expected, turn)
        problems += checks.fact_problems(expected, turn)
        problems += checks.forbidden_problems(result.option("never_says", []), turn)
    if judge:
        problems += await checks.judge_problems(judge, case, actual)
    if problems:
        problems += [checks.transcript(turn) for turn in actual]
    return problems


def report(results: list[Result], runs: int) -> str:
    lines = ["| Agent | Case | Passed |", "|---|---|---|"]
    details = []
    for result in results:
        name = result.case.eval_id + (" (must always pass)" if result.critical else "")
        lines.append(f"| {result.agent} | {name} | {result.passed} of {runs} |")
        for number, problems in enumerate(result.attempts, 1):
            details += [
                f"- {result.agent}/{result.case.eval_id}, run {number}: {problem}"
                for problem in problems
            ]
    if details:
        lines += ["", "What went wrong:", "", *details]
    return "\n".join(lines)


def verdict(results: list[Result], runs: int, share: float) -> str | None:
    """Why this isn't good enough, or None. Money and privacy cases get no second chance."""
    failed = [f"{r.agent}/{r.case.eval_id}" for r in results if r.critical and r.passed < runs]
    if failed:
        return f"These must always pass: {', '.join(failed)}"
    passed = sum(result.passed for result in results) / (runs * len(results))
    if passed < share:
        return f"{passed:.0%} passed, {share:.0%} is needed"
    return None


def gemini(name: str) -> Callable[[str], BaseLlm]:
    """The model for all agents, with a login that works outside Google Cloud too."""
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    # ADK reads this in many places. The agents set it to true when they load.
    os.environ["GOOGLE_GENAI_USE_ENTERPRISE"] = "false" if key else "true"
    os.environ["GOOGLE_CLOUD_LOCATION"] = "us"  # For the judge. The agents get it below.
    login = {"enterprise": False, "api_key": key} if key else {"enterprise": True, "location": "us"}
    # Waits long enough for a limit per minute to pass.
    patient = types.HttpRetryOptions(attempts=8, initial_delay=4, max_delay=60)
    return lambda agent: Gemini(model=name, client_kwargs=login, retry_options=patient)


async def main(arguments: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m evals.run", description=__doc__.split("\n")[0])
    parser.add_argument("agents", nargs="*", metavar="agent", help=f"one of {', '.join(SETS)}")
    parser.add_argument("--case", help="only the case with this name")
    parser.add_argument("--runs", type=int, default=1, help="how often to ask each question")
    parser.add_argument("--model", default="gemini-3.8-flash")
    parser.add_argument("--judge", help="model that judges the answers, by default the same")
    parser.add_argument("--no-judge", action="store_true", help="only the checks in plain code")
    parser.add_argument("--share", type=float, default=0.9, help="share of runs that has to pass")
    parser.add_argument("--report", type=Path, help="also write the result to this file")
    options = parser.parse_args(arguments)
    agents = options.agents or SETS
    if unknown := set(agents) - set(SETS):
        parser.error(f"there is no eval set for {', '.join(sorted(unknown))}")
    if options.runs < 1:
        parser.error("--runs has to be at least 1")
    if not (os.environ.get("GEMINI_API_KEY", "").strip() or os.environ.get("GOOGLE_CLOUD_PROJECT")):
        parser.error("set GEMINI_API_KEY, or GOOGLE_CLOUD_PROJECT for Gemini on Google Cloud")

    for name, value in world.SETTINGS.items():
        os.environ.setdefault(name, value)
    import desk.settings  # noqa: F401  Sets the switch that gemini() has the last word on.

    model = gemini(options.model)
    judge = None if options.no_judge else options.judge or options.model
    results = [
        Result(agent, case)
        for agent in agents
        for case in load(agent).eval_cases
        if options.case in (None, case.eval_id)
    ]
    if not results:
        parser.error(f"no case is called {options.case}")
    for result in results:
        for _ in range(options.runs):
            with redirect_stdout(io.StringIO()):  # The agents write their audit log there.
                problems = await attempt(result, model, judge)
            result.attempts.append(problems)
            mark = "FAIL" if problems else "pass"
            print(f"{mark}  {result.agent}/{result.case.eval_id}", *problems, sep="\n      ")
            if any(OUT_OF_QUOTA in problem for problem in problems):
                print("\nStopped, because the quota for this model is used up. This isn't a score.")
                return 2

    text = f"Model: {options.model}. Judge: {judge or 'none'}.\n\n{report(results, options.runs)}"
    problem = verdict(results, options.runs, options.share)
    if options.report:
        options.report.write_text(f"{text}\n\n{problem or 'Good enough.'}\n")
    passed = sum(result.passed for result in results)
    print(f"\n{passed} of {len(results) * options.runs} passed. {problem or 'Good enough.'}")
    return 1 if problem else 0


if __name__ == "__main__":
    # An agent's errors end up in the result. The judge's only show up here.
    logging.basicConfig(level=logging.CRITICAL)
    logging.getLogger("google_adk.google.adk.evaluation").setLevel(logging.WARNING)
    sys.exit(asyncio.run(main()))
