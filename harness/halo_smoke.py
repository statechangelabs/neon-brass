#!/usr/bin/env python3
"""Offline SFT check for a local Halo installation and Qwen3 tokenizer.

Loads an existing scripted actions-sft.jsonl. Random weights, CPU only.
No remote model, Hub dataset, distributed launch or checkpoint. See docs/training-record.md.
"""
import argparse
import json
import os
from pathlib import Path
from statistics import median
from time import monotonic

from common import read_jsonl
from halo_adapter import config_snippet

MARKER = "<|im_start|>assistant\n"


def snippet(source, limit):
    return (config_snippet("sft", json.dumps(str(source.resolve()))) +
            f"assistant_message_template: {json.dumps(MARKER)}\nmax_length: {limit}\n")


def check(source: Path, tokenizer_dir: Path, out_dir: Path, count=100):
    start = monotonic()
    source = source.resolve(strict=True)
    tokenizer_dir = tokenizer_dir.resolve(strict=True)
    if not source.is_file() or source.suffix != ".jsonl" or not tokenizer_dir.is_dir():
        raise ValueError("expected a local actions-sft.jsonl and a local tokenizer directory")
    os.environ.update(HF_HUB_OFFLINE="1", HF_HUB_DISABLE_TELEMETRY="1", WANDB_MODE="disabled")
    import torch
    from halo.data.sources.loading import load_dataset_from_source
    from halo.data.pipeline.text_rows import tokenize_training_row
    from halo.data.completion_spans import build_training_labels
    from halo.kernels.logprobs import cross_entropy_sum, next_token_targets
    from transformers import AutoTokenizer, Qwen3Config, Qwen3ForCausalLM
    from datasets import Dataset
    from trl import SFTConfig, SFTTrainer

    torch.manual_seed(17)
    torch.set_num_threads(1)
    tokenizer = AutoTokenizer.from_pretrained(str(tokenizer_dir), local_files_only=True)
    context = json.loads((tokenizer_dir / "config.json").read_text())["max_position_embeddings"]
    raw = load_dataset_from_source(str(source))["train"]
    if not 0 < count <= len(raw):
        raise ValueError(f"requested {count} of {len(raw)} rows")
    # Cover the file in order. No choice based on return, length or result.
    indices = {i * len(raw) // count for i in range(count)}
    examples, lengths, games, all_lengths = [], [], set(), []
    eos = frozenset({tokenizer.eos_token_id})
    for index, original in enumerate(read_jsonl(source)):
        row = raw[index]
        if row["prompt"] != original["prompt"] or row["tools"] != original["tools"]:
            raise ValueError(f"the loader changed the prompt or tools in row {index}")
        if [m["role"] for m in row["prompt"]] != ["system", "user", "assistant"]:
            raise ValueError("expected single-turn SFT")
        encoded = tokenize_training_row(row, tokenizer, eos, conversation_field="prompt", tools_field="tools")
        all_lengths.append(len(encoded["input_ids"]))
        if index not in indices:
            continue
        games.add(row["metadata"]["match_id"])
        ids = torch.tensor([encoded["input_ids"]], dtype=torch.long)
        labels = build_training_labels(ids, tokenizer, MARKER, True,
                                       attention_mask=torch.ones_like(ids), eos_token_ids=eos)
        answer = tokenizer.decode(labels[labels != -100].tolist())
        assistant = row["prompt"][-1]
        calls = [json.loads(part.split("</tool_call>", 1)[0]) for part in answer.split("<tool_call>")[1:]]
        if (not answer.strip() or assistant["content"] not in answer
                or calls != [c["function"] for c in assistant["tool_calls"]]
                or row["prompt"][1]["content"] in answer):
            raise ValueError(f"wrong completion labels at row {index}")
        lengths.append(ids.numel())
        examples.append((ids, labels))
    if len(examples) != count or len(all_lengths) != len(raw) or max(all_lengths) > context:
        raise ValueError(f"loaded {len(examples)} examples, need {max(all_lengths)} tokens, context {context}")

    batches = []
    for ids, labels in examples:
        y = next_token_targets(labels)
        batches.append((ids, y != -100, y[y != -100]))
    vocab = len(tokenizer)
    targets = sum(y.numel() for _, _, y in batches)
    cfg = Qwen3Config(vocab_size=vocab, hidden_size=16, intermediate_size=32, head_dim=16,
                      num_hidden_layers=1, num_attention_heads=1, num_key_value_heads=1,
                      max_position_embeddings=context, use_cache=False, tie_word_embeddings=True,
                      bos_token_id=tokenizer.bos_token_id, eos_token_id=tokenizer.eos_token_id,
                      pad_token_id=tokenizer.pad_token_id)
    model = Qwen3ForCausalLM(cfg).cpu()
    limit = min(context, 1 << (max(all_lengths) - 1).bit_length())
    result = dict(loaded=len(raw), longest_in_file=max(all_lengths), max_length=limit,
                  sampled=count, games=len(games), targets=targets, context=context,
                  tokens=dict(min=min(lengths), median=median(lengths), max=max(lengths)),
                  fit={k: sum(n <= k for n in lengths) for k in (2048, 4096, 8192, context)},
                  parameters=sum(p.numel() for p in model.parameters()), vocabulary=vocab)
    print(json.dumps(result), flush=True)

    # Use the same tokens and the same denominator before and after the pass.
    @torch.no_grad()
    def measure():
        total = 0.
        model.eval()
        for ids, mask, target in batches:
            hidden = model.model(input_ids=ids).last_hidden_state
            loss = cross_entropy_sum(model.lm_head(hidden[mask]), target)
            if not torch.isfinite(loss):
                raise ValueError("non-finite loss")
            total += loss.item()
        return total / targets

    # Halo's distributed wrapper imports GPU-only kernels. Its underlying
    # TRL trainer can run the already tokenized, completion-masked rows on CPU.
    data = Dataset.from_list([dict(input_ids=x[0].tolist(), labels=y[0].tolist()) for x, y in examples])
    args = SFTConfig(output_dir=str(out_dir), dataset_kwargs={"skip_prepare_dataset": True},
                     max_length=limit, loss_type="chunked_nll", use_cpu=True, bf16=False, fp16=False,
                     gradient_checkpointing=False, gradient_accumulation_steps=1, per_device_train_batch_size=1,
                     num_train_epochs=1, learning_rate=0.01, lr_scheduler_type="constant", optim="adamw_torch",
                     seed=17, save_strategy="no", report_to="none", push_to_hub=False, disable_tqdm=True,
                     dataloader_pin_memory=False, logging_steps=25)
    trainer = SFTTrainer(model=model, args=args, processing_class=tokenizer, train_dataset=data)
    result["before"] = measure()
    result["steps"] = trainer.train().global_step
    result["after"] = measure()
    result["seconds"] = round(monotonic() - start, 2)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("tokenizer_dir", type=Path)
    parser.add_argument("--count", type=int, default=100)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if args.out.suffix != ".json" or args.out.resolve().is_relative_to(args.tokenizer_dir.resolve()):
        parser.error("choose an output .json file outside the tokenizer directory")
    report = check(args.source, args.tokenizer_dir, args.out.parent, args.count)
    args.out.with_suffix(".qwen3.yaml").write_text(snippet(args.source, report["max_length"]))
    args.out.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report))
