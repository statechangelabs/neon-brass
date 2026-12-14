extends RefCounted
## The v2 rules-prompt budget (docs/depth.md P5, issue #71), shared by every test that checks it: test_prompt_v2 (plain
## v2, friction at every level) and test_mechs (mechs, mechs with friction at every level). It covers the native-tools
## system prompts an LLM seat uses. Counted as characters / 4, as v1's "1,040 tokens" always was; Gemma's tokenizer
## counts more (plain v2: 2,420 here, about 3,100 by Gemma; docs/data-v2.md).

const TOKENS := 3000


## The budget's count: characters / 4, rounded down.
static func tokens(text: String) -> int:
	return text.length() / 4
