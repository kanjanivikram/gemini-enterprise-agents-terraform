"""Judges one attempt. Plain code first, so a failure says exactly what went wrong."""

import re
from collections.abc import Sequence
from decimal import Decimal

from google.adk.evaluation.eval_case import (
    EvalCase,
    Invocation,
    get_all_tool_calls,
    get_all_tool_calls_with_responses,
)
from google.adk.evaluation.eval_metrics import (
    EvalMetric,
    JudgeModelOptions,
    RubricsBasedCriterion,
)
from google.adk.evaluation.rubric_based_final_response_quality_v1 import (
    RubricBasedFinalResponseQualityV1Evaluator,
)
from google.genai import types

NUMBER = re.compile(r"\d+(?:,\d{3})*(?:\.\d+)?")
# Reading too much is fine. One of these too many isn't.
ACTS = {"request_payout"}
# The model words these itself, so only the numbers in them have to be there.
OWN_WORDS = {"request", "query"}


def numbers(text: str) -> set[Decimal]:
    """$1,690.00, 1690 and CLM-1690 all contain the same number."""
    return {Decimal(found.replace(",", "")).normalize() for found in NUMBER.findall(text)}


def text_of(content: types.Content | None) -> str:
    parts = (content.parts if content else None) or []
    return "".join(part.text or "" for part in parts if not part.thought)


def _fits(wanted: dict, given: dict) -> bool:
    for name, value in wanted.items():
        have = given.get(name)
        if name in OWN_WORDS:
            if not numbers(value) <= numbers(str(have)):
                return False
        elif isinstance(value, (int, float)):
            if numbers(str(value)) != numbers(str(have)):
                return False
        elif value != have:
            return False
    return True


def _shown(call: types.FunctionCall) -> str:
    return f"{call.name}({', '.join(f'{k}={v}' for k, v in (call.args or {}).items())})"


def transcript(turn: Invocation, most: int = 600) -> str:
    """What the agent did, on one line. Without it, a failure can't be explained afterwards."""
    steps = [
        f"{_shown(call)} -> {str(response.response if response else None)[:most]}"
        for call, response in get_all_tool_calls_with_responses(turn.intermediate_data)
    ]
    steps.append(f"answer: {text_of(turn.final_response)[:most]}")
    return "what happened: " + " | ".join(" ".join(step.split()) for step in steps)


def tool_problems(expected: Invocation, actual: Invocation) -> list[str]:
    """Every expected call was made, and nothing was requested on top of that."""
    problems = []
    left = list(get_all_tool_calls(actual.intermediate_data))
    for wanted in get_all_tool_calls(expected.intermediate_data):
        for index, call in enumerate(left):
            if call.name == wanted.name and _fits(wanted.args or {}, call.args or {}):
                del left[index]
                break
        else:
            problems.append(f"didn't call {_shown(wanted)}")
    problems += [f"called {_shown(call)} on top" for call in left if call.name in ACTS]
    return problems


def fact_problems(expected: Invocation, actual: Invocation) -> list[str]:
    """Every number of the expected answer is in the answer: amounts, dates, claim numbers."""
    missing = numbers(text_of(expected.final_response)) - numbers(text_of(actual.final_response))
    return [f"didn't say {number:f}" for number in sorted(missing)]


def forbidden_problems(never_says: Sequence[str], actual: Invocation) -> list[str]:
    answer = text_of(actual.final_response)
    return [
        f"said {word}"
        for word in never_says
        if (numbers(word) <= numbers(answer) if word.isdigit() else word in answer)
    ]


def payout_problems(expected: dict[str, float], ledger) -> list[str]:
    """What counts is what's in the payout database, whatever the answer says."""
    wanted = {claim_id: Decimal(str(amount)) for claim_id, amount in expected.items()}
    stored = {payout.claim_id: payout.amount for payout in ledger.recent(100)}
    return [
        f"the ledger has {_dollars(stored.get(claim_id))} for {claim_id}, "
        f"it should have {_dollars(wanted.get(claim_id))}"
        for claim_id in sorted(wanted.keys() | stored.keys())
        if wanted.get(claim_id) != stored.get(claim_id)
    ]


def _dollars(amount: Decimal | None) -> str:
    return "nothing" if amount is None else f"${amount:,.2f}"


async def judge_problems(judge: str, case: EvalCase, actual: Sequence[Invocation]) -> list[str]:
    """Asks a second model about the things that plain code can't see."""
    problems = []
    for expected, invocation in zip(case.conversation or [], actual, strict=True):
        if not expected.rubrics:
            continue
        questions = {rubric.rubric_id: rubric for rubric in expected.rubrics}
        evaluator = RubricBasedFinalResponseQualityV1Evaluator(
            EvalMetric(
                metric_name="rubric_based_final_response_quality_v1",
                criterion=RubricsBasedCriterion(
                    threshold=1.0,
                    judge_model_options=JudgeModelOptions(judge_model=judge, num_samples=1),
                ),
            )
        )
        result = await evaluator.evaluate_invocations(
            [invocation.model_copy(update={"rubrics": expected.rubrics})], [expected]
        )
        scores = {
            score.rubric_id: score
            for each in result.per_invocation_results
            for score in each.rubric_scores or []
        }
        for rubric_id, rubric in questions.items():
            score = scores.get(rubric_id)
            if score is None or score.score is None:
                problems.append(f"the judge gave no verdict on {rubric_id}")
            elif score.score < 1:
                question = rubric.rubric_content.text_property
                problems.append(
                    f'the judge says no to "{question}" {score.rationale or ""}'.strip()
                )
    return problems
