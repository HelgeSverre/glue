// GENERATED — DO NOT EDIT.
// Source: docs/reference/models.yaml
// Regenerate with: dart run tool/gen_models.dart
// ignore_for_file: lines_longer_than_80_chars

import 'package:glue_core/glue_core.dart';

const String _bundledCatalogJson = r'''
{
  "version": 1,
  "updated_at": "2026-12-29",
  "defaults": {
    "model": "anthropic/claude-sonnet-5-6",
    "small_model": "openai/gpt-6-luna",
    "local_model": "ollama/qwen3.8:27b"
  },
  "capabilities": {
    "chat": "Text chat.",
    "streaming": "Incremental token streaming.",
    "tools": "Tool calling or function calling.",
    "parallel_tools": "Parallel tool-call execution in a single turn.",
    "vision": "Image input.",
    "files": "File upload or file reference support.",
    "json": "Structured JSON output.",
    "reasoning": "Explicit reasoning effort or thinking controls.",
    "coding": "Strong code generation and code review behavior.",
    "local": "Runs locally or on a user-controlled endpoint.",
    "browser": "Suitable for browser/research workflows.",
    "binary_tool_results": "Accepts binary or multimodal tool-result payloads."
  },
  "providers": {
    "anthropic": {
      "id": "anthropic",
      "name": "Anthropic",
      "adapter": "anthropic",
      "auth": {
        "kind": "api_key",
        "env_var": "ANTHROPIC_API_KEY",
        "help_url": "https://platform.claude.com/settings/keys"
      },
      "models": {
        "claude-fable-5-2": {
          "id": "claude-fable-5-2",
          "name": "Claude Fable 5.2",
          "api_id": "claude-fable-5-2",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "premium",
          "notes": "Anthropic's frontier deep-reasoning model for long-horizon agentic work. Adaptive thinking is always on. $8/$40 per input/output MTok ($0.20 cache read); Covered Model (30-day retention).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "anthropic_adaptive"
          }
        },
        "claude-opus-5-6": {
          "id": "claude-opus-5-6",
          "name": "Claude Opus 5.6",
          "api_id": "claude-opus-5-6",
          "recommended": true,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "premium",
          "notes": "Flagship agentic coding and complex engineering model. Adaptive thinking is always on. $4/$20 per input/output MTok ($0.20 cache read); Covered Model (30-day retention).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "anthropic_adaptive"
          }
        },
        "claude-sonnet-5-6": {
          "id": "claude-sonnet-5-6",
          "name": "Claude Sonnet 5.6",
          "api_id": "claude-sonnet-5-6",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "medium",
          "notes": "Best everyday balance of speed, intelligence, and ZDR compatibility. Adaptive thinking is always on. $2/$10 per input/output MTok ($0.10 cache read).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "anthropic_adaptive"
          }
        },
        "claude-haiku-5-5": {
          "id": "claude-haiku-5-5",
          "name": "Claude Haiku 5.5",
          "api_id": "claude-haiku-5-5",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "low",
          "notes": "Fast small_model candidate for summaries and focused subagent work with optional adaptive thinking. $0.10/$0.50 per MTok up to 100K input tokens; $0.50/$2.50 above 100K.",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "anthropic_adaptive"
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": "https://api.anthropic.com",
      "docs_url": "https://platform.claude.com/docs/en/models/overview",
      "request_headers": {}
    },
    "openai": {
      "id": "openai",
      "name": "OpenAI",
      "adapter": "openai",
      "auth": {
        "kind": "api_key",
        "env_var": "OPENAI_API_KEY",
        "help_url": "https://platform.openai.com/api-keys"
      },
      "models": {
        "gpt-6.3-astra": {
          "id": "gpt-6.3-astra",
          "name": "GPT-6.3 Astra",
          "api_id": "gpt-6.3-astra",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "premium",
          "notes": "OpenAI's frontier multimodal and autonomous coding flagship via the Responses API. Reasoning is always on (low through max). $8/$40 per MTok up to 272K input ($16/$60 above 272K).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "responses"
          }
        },
        "gpt-6.2-sol": {
          "id": "gpt-6.2-sol",
          "name": "GPT-6.2 Sol",
          "api_id": "gpt-6.2-sol",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "standard",
          "cost": "medium",
          "notes": "Default OpenAI flagship for everyday coding and reasoning via the Responses API. Reasoning is always on (low through max). $2/$10 per MTok up to 272K input ($4/$15 above 272K).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "responses"
          }
        },
        "gpt-6.1-terra": {
          "id": "gpt-6.1-terra",
          "name": "GPT-6.1 Terra",
          "api_id": "gpt-6.1-terra",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "medium",
          "notes": "Fast visual and computer-use workhorse via the Responses API, supporting reasoning effort off through max. $1/$5 per MTok up to 272K input ($2/$7.50 above 272K).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "responses"
          }
        },
        "gpt-6-luna": {
          "id": "gpt-6-luna",
          "name": "GPT-6 Luna",
          "api_id": "gpt-6-luna",
          "recommended": true,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "low",
          "notes": "Default small_model for titles, summaries, and high-volume subagent tasks via the Responses API. $0.10/$0.50 per MTok up to 272K input ($0.20/$0.75 above 272K).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "responses"
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": "https://api.openai.com/v1",
      "docs_url": "https://developers.openai.com/api/docs/models",
      "request_headers": {}
    },
    "gemini": {
      "id": "gemini",
      "name": "Google Gemini",
      "adapter": "gemini",
      "auth": {
        "kind": "api_key",
        "env_var": "GEMINI_API_KEY",
        "help_url": "https://aistudio.google.com/apikey"
      },
      "models": {
        "gemini-4-carbon": {
          "id": "gemini-4-carbon",
          "name": "Gemini 4 Carbon",
          "api_id": "gemini-4-carbon",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding",
            "browser"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "slower",
          "cost": "high",
          "notes": "Flagship deep-reasoning Gemini 4 model (Paid tier). Supports low through high thinking with 95% implicit cache discount. $4/$20 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "gemini_level"
          }
        },
        "gemini-4-neon": {
          "id": "gemini-4-neon",
          "name": "Gemini 4 Neon",
          "api_id": "gemini-4-neon",
          "recommended": true,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding",
            "browser"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "standard",
          "cost": "high",
          "notes": "Fast interactive coding and reasoning Gemini 4 flagship (Paid tier). Supports low through xhigh thinking. $3/$15 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "gemini_level"
          }
        },
        "gemini-helium": {
          "id": "gemini-helium",
          "name": "Gemini Helium",
          "api_id": "gemini-helium",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding",
            "browser"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "medium",
          "notes": "Default GA Gemini model for everyday coding and multistep tool use (Free and Paid tiers). Supports minimal through xhigh thinking. $1.50/$7.50 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "minimal",
              "low",
              "medium",
              "high",
              "xhigh"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "gemini_level"
          }
        },
        "gemini-3.5-flash-lite": {
          "id": "gemini-3.5-flash-lite",
          "name": "Gemini 3.5 Flash-Lite",
          "api_id": "gemini-3.5-flash-lite",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "low",
          "notes": "Fastest cost-efficient GA Gemini tier (Free and Paid tiers). $0.30/$2.50 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "minimal",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "minimal",
            "show_thoughts": false,
            "transport": "gemini_level"
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": null,
      "docs_url": "https://aistudio.google.com/docs/models",
      "request_headers": {}
    },
    "opencode-go": {
      "id": "opencode-go",
      "name": "OpenCode Go",
      "adapter": "openai",
      "auth": {
        "kind": "api_key",
        "env_var": "OPENCODE_API_KEY",
        "help_url": "https://opencode.ai/console"
      },
      "models": {
        "deepseek-v4.1-flash": {
          "id": "deepseek-v4.1-flash",
          "name": "DeepSeek V4.1 Flash",
          "api_id": "deepseek-v4.1-flash",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "subscription",
          "notes": "Standout 1M-context multimodal agentic coder via OpenCode Go (1214 snapshot, ZDR, $0.15/$0.60 equivalent included in Go).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": null
          }
        },
        "kimi-k3.2-flash": {
          "id": "kimi-k3.2-flash",
          "name": "Kimi K3.2 Flash",
          "api_id": "kimi-k3.2-flash",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "subscription",
          "notes": "Fast 1M-context multimodal coding model via OpenCode Go.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": null
          }
        },
        "glm-5.3": {
          "id": "glm-5.3",
          "name": "GLM-5.3",
          "api_id": "glm-5.3",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 131072,
          "speed": "standard",
          "cost": "subscription",
          "notes": "Flagship 1M-context GLM model for long-horizon coding via OpenCode Go (ZDR).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": null
          }
        },
        "deepseek-v4-pro": {
          "id": "deepseek-v4-pro",
          "name": "DeepSeek V4 Pro",
          "api_id": "deepseek-v4-pro",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "subscription",
          "notes": "Deeper DeepSeek reasoning tier via OpenCode Go (ZDR).",
          "reasoning": {
            "efforts": [
              "auto",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": null
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": "https://opencode.ai/inference/go/openai/v1",
      "docs_url": "https://opencode.ai/docs/console/go/",
      "request_headers": {}
    },
    "mistral": {
      "id": "mistral",
      "name": "Mistral AI",
      "adapter": "openai",
      "auth": {
        "kind": "api_key",
        "env_var": "MISTRAL_API_KEY",
        "help_url": "https://console.mistral.ai/api-keys"
      },
      "models": {
        "mistral-large-4": {
          "id": "mistral-large-4",
          "name": "Mistral Large 4",
          "api_id": "mistral-large-4",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 262144,
          "speed": "standard",
          "cost": "medium",
          "notes": "GA 1M-context multimodal flagship MoE (ZDR-eligible). Reasoning is always on (low, medium, or high). $0.70/$2.10 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "mistral_effort"
          }
        },
        "mistral-5-flash": {
          "id": "mistral-5-flash",
          "name": "Mistral 5 Flash",
          "api_id": "mistral-5-flash",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 262144,
          "speed": "fast",
          "cost": "low",
          "notes": "Public Preview coding flagship MoE (422B/24B active) with 1M context and low/high/max reasoning. $0.21/$0.60 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "mistral_effort"
          }
        },
        "mistral-5-nano": {
          "id": "mistral-5-nano",
          "name": "Mistral 5 Nano",
          "api_id": "mistral-5-nano",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 262144,
          "speed": "fast",
          "cost": "low",
          "notes": "Public Preview compact 1M-context MoE (95B/6.7B active) with low/high/max reasoning. $0.105/$0.30 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "mistral_effort"
          }
        },
        "mistral-small-2603": {
          "id": "mistral-small-2603",
          "name": "Mistral Small 4",
          "api_id": "mistral-small-2603",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 262144,
          "max_output_tokens": null,
          "speed": "fast",
          "cost": "low",
          "notes": "GA ZDR-eligible lightweight fallback supporting off/high reasoning. $0.15/$0.60 per input/output MTok.",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "high"
            ],
            "default_effort": "auto",
            "show_thoughts": false,
            "transport": "mistral_effort"
          }
        }
      },
      "compatibility": "mistral",
      "enabled": true,
      "base_url": "https://api.mistral.ai/v1",
      "docs_url": "https://docs.mistral.ai/models",
      "request_headers": {}
    },
    "groq": {
      "id": "groq",
      "name": "Groq",
      "adapter": "openai",
      "auth": {
        "kind": "api_key",
        "env_var": "GROQ_API_KEY",
        "help_url": "https://console.groq.com/keys"
      },
      "models": {
        "gpt-oss-120b": {
          "id": "gpt-oss-120b",
          "name": "GPT-OSS 120B",
          "api_id": "openai/gpt-oss-120b",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 131072,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "low",
          "notes": "Flagship production reasoning and coding model on Groq (~500 tok/s, $0.33/$0.71 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "groq_effort"
          }
        },
        "qwen3.8-27b": {
          "id": "qwen3.8-27b",
          "name": "Qwen3.8 27B",
          "api_id": "qwen/qwen3.8-27b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 131072,
          "max_output_tokens": 16384,
          "speed": "fast",
          "cost": "low",
          "notes": "Multimodal vision, coding, and reasoning preview model on Groq (~450 tok/s, $0.80/$4.00 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "auto",
            "show_thoughts": false,
            "transport": "groq_effort"
          }
        },
        "gpt-oss-20b": {
          "id": "gpt-oss-20b",
          "name": "GPT-OSS 20B",
          "api_id": "openai/gpt-oss-20b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 131072,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "low",
          "notes": "Ultra-fast lightweight reasoning and coding model on Groq (~1,000 tok/s, $0.17/$0.36 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "groq_effort"
          }
        }
      },
      "compatibility": "groq",
      "enabled": true,
      "base_url": "https://api.groq.com/openai/v1",
      "docs_url": "https://console.groq.com/docs/models",
      "request_headers": {}
    },
    "ollama": {
      "id": "ollama",
      "name": "Ollama",
      "adapter": "ollama",
      "auth": {
        "kind": "none",
        "env_var": null,
        "help_url": null
      },
      "models": {
        "qwen3.8:27b": {
          "id": "qwen3.8:27b",
          "name": "Qwen3.8 27B",
          "api_id": "qwen3.8:27b",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding",
            "local"
          ],
          "context_window": 256000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Default local coding and agentic generalist. 27B dense with vision, tools, and thinking (~19 GB; fits 24-32 GB machines).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high"
            ],
            "default_effort": "auto",
            "show_thoughts": false,
            "transport": "ollama_think"
          }
        },
        "qwen4:35b-a3b": {
          "id": "qwen4:35b-a3b",
          "name": "Qwen4 35B-A3B (MoE)",
          "api_id": "qwen4:35b-a3b",
          "recommended": true,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding",
            "local"
          ],
          "context_window": 1000000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Flagship local hybrid MoE (35B total / 3B active, ~37 GB, 1M context, vision + 4-level thinking). Needs 48-64 GB+ unified memory.",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "high",
              "xhigh"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "ollama_think"
          }
        },
        "gemma4:26b": {
          "id": "gemma4:26b",
          "name": "Gemma 4 26B (MoE)",
          "api_id": "gemma4:26b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding",
            "local"
          ],
          "context_window": 256000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Fast compact multimodal MoE with native function calling and thinking (~18 GB, 256K context).",
          "reasoning": {
            "efforts": [
              "auto",
              "off"
            ],
            "default_effort": "auto",
            "show_thoughts": false,
            "transport": "ollama_think"
          }
        },
        "devstral-small-2:24b": {
          "id": "devstral-small-2:24b",
          "name": "Devstral Small 2 24B",
          "api_id": "devstral-small-2:24b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "coding",
            "local"
          ],
          "context_window": 384000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Mistral's fast non-thinking SWE-agent coding model (~15 GB, 384K context, vision + tools).",
          "reasoning": null
        },
        "mistral-5-nano:95b-a7b": {
          "id": "mistral-5-nano:95b-a7b",
          "name": "Mistral 5 Nano 95B-A7B (MoE)",
          "api_id": "mistral-5-nano:95b-a7b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "json",
            "reasoning",
            "coding",
            "local"
          ],
          "context_window": 1000000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Workstation-tier local MoE (95B total / 6.7B active, ~54 GB, 1M context, tools + thinking). Needs 64 GB+ RAM.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "ollama_think"
          }
        },
        "gemma4:e4b": {
          "id": "gemma4:e4b",
          "name": "Gemma 4 E4B",
          "api_id": "gemma4:e4b",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "local"
          ],
          "context_window": 128000,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Compact multimodal laptop tier (~7-9 GB, 128K context, vision + tools + thinking). Fits 16 GB laptops.",
          "reasoning": {
            "efforts": [
              "auto",
              "off"
            ],
            "default_effort": "auto",
            "show_thoughts": false,
            "transport": "ollama_think"
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": "http://localhost:11434",
      "docs_url": "https://ollama.com/library",
      "request_headers": {}
    },
    "copilot": {
      "id": "copilot",
      "name": "GitHub Copilot",
      "adapter": "copilot",
      "auth": {
        "kind": "oauth",
        "env_var": null,
        "help_url": "https://github.com/login/device"
      },
      "models": {
        "claude-sonnet-5.6": {
          "id": "claude-sonnet-5.6",
          "name": "Claude Sonnet 5.6 (via Copilot)",
          "api_id": "claude-sonnet-5.6",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "subscription",
          "notes": "Default Copilot model across all paid plans (incl. Pro, ZDR-eligible). Uses dotted Copilot Claude ID.",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": null
          }
        },
        "claude-opus-5.6": {
          "id": "claude-opus-5.6",
          "name": "Claude Opus 5.6 (via Copilot)",
          "api_id": "claude-opus-5.6",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "subscription",
          "notes": "Top-tier Anthropic coding model via Copilot (Pro+, Max, Business, Enterprise).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": null
          }
        },
        "gpt-6.3-astra": {
          "id": "gpt-6.3-astra",
          "name": "GPT-6.3 Astra (via Copilot)",
          "api_id": "gpt-6.3-astra",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "subscription",
          "notes": "OpenAI autonomous coding flagship via Copilot (Pro+, Max, Business, Enterprise).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": null
          }
        },
        "gpt-6.1-terra": {
          "id": "gpt-6.1-terra",
          "name": "GPT-6.1 Terra (via Copilot)",
          "api_id": "gpt-6.1-terra",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "subscription",
          "notes": "Everyday OpenAI model available on all paid Copilot plans (incl. Pro).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": null
          }
        },
        "gemini-helium": {
          "id": "gemini-helium",
          "name": "Gemini Helium (via Copilot)",
          "api_id": "gemini-helium",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "subscription",
          "notes": "Fast Google Gemini flagship available on all paid Copilot plans (incl. Pro).",
          "reasoning": null
        },
        "gemini-4-neon": {
          "id": "gemini-4-neon",
          "name": "Gemini 4 Neon (via Copilot)",
          "api_id": "gemini-4-neon",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "standard",
          "cost": "subscription",
          "notes": "High-capability Google coding model via Copilot (Pro+, Max, Business, Enterprise).",
          "reasoning": null
        },
        "gpt-5.3-codex": {
          "id": "gpt-5.3-codex",
          "name": "GPT-5.3 Codex (via Copilot LTS)",
          "api_id": "gpt-5.3-codex",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "subscription",
          "notes": "GitHub Copilot Base and LTS fallback model across all paid plans (supported through March 2027).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": null
          }
        }
      },
      "compatibility": null,
      "enabled": true,
      "base_url": "https://api.githubcopilot.com",
      "docs_url": "https://docs.github.com/en/copilot/reference/ai-models/supported-models",
      "request_headers": {}
    },
    "openrouter": {
      "id": "openrouter",
      "name": "OpenRouter",
      "adapter": "openai",
      "auth": {
        "kind": "api_key",
        "env_var": "OPENROUTER_API_KEY",
        "help_url": "https://openrouter.ai/keys"
      },
      "models": {
        "claude-sonnet-5.6": {
          "id": "claude-sonnet-5.6",
          "name": "Claude Sonnet 5.6 via OpenRouter",
          "api_id": "anthropic/claude-sonnet-5.6",
          "recommended": true,
          "default": true,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "provider_routed",
          "notes": "Default Anthropic flagship routed through one OpenRouter key ($2/$10 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "claude-opus-5.6": {
          "id": "claude-opus-5.6",
          "name": "Claude Opus 5.6 via OpenRouter",
          "api_id": "anthropic/claude-opus-5.6",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1000000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "provider_routed",
          "notes": "Top-tier Anthropic coding flagship via OpenRouter ($4/$20 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "gpt-6.3-astra": {
          "id": "gpt-6.3-astra",
          "name": "GPT-6.3 Astra via OpenRouter",
          "api_id": "openai/gpt-6.3-astra",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "slower",
          "cost": "provider_routed",
          "notes": "OpenAI frontier coding flagship via OpenRouter ($8/$40 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "gpt-6.2-sol": {
          "id": "gpt-6.2-sol",
          "name": "GPT-6.2 Sol via OpenRouter",
          "api_id": "openai/gpt-6.2-sol",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "standard",
          "cost": "provider_routed",
          "notes": "Everyday OpenAI flagship via OpenRouter ($2/$10 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "gpt-6-luna": {
          "id": "gpt-6-luna",
          "name": "GPT-6 Luna via OpenRouter",
          "api_id": "openai/gpt-6-luna",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1050000,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "provider_routed",
          "notes": "Small-model fallback through OpenRouter ($0.10/$0.50 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "medium",
              "high",
              "xhigh",
              "max"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "gemini-helium": {
          "id": "gemini-helium",
          "name": "Gemini Helium via OpenRouter",
          "api_id": "google/gemini-helium",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "files",
            "json",
            "reasoning",
            "coding",
            "browser"
          ],
          "context_window": 1048576,
          "max_output_tokens": 65536,
          "speed": "fast",
          "cost": "provider_routed",
          "notes": "Fast multimodal Gemini flagship via OpenRouter ($1.50/$7.50 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "minimal",
              "low",
              "medium",
              "high",
              "xhigh"
            ],
            "default_effort": "medium",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        },
        "deepseek-v4.1-flash": {
          "id": "deepseek-v4.1-flash",
          "name": "DeepSeek V4.1 Flash via OpenRouter",
          "api_id": "deepseek/deepseek-v4.1-flash-1214",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "tools",
            "vision",
            "json",
            "reasoning",
            "coding"
          ],
          "context_window": 1048576,
          "max_output_tokens": 128000,
          "speed": "fast",
          "cost": "provider_routed",
          "notes": "Ultra-low-cost 1M-context open-weight coder via OpenRouter ($0.02/$0.10 per MTok).",
          "reasoning": {
            "efforts": [
              "auto",
              "off",
              "low",
              "high",
              "max"
            ],
            "default_effort": "high",
            "show_thoughts": false,
            "transport": "openrouter_reasoning"
          }
        }
      },
      "compatibility": "openrouter",
      "enabled": false,
      "base_url": "https://openrouter.ai/api/v1",
      "docs_url": "https://openrouter.ai/docs/",
      "request_headers": {
        "HTTP-Referer": "https://getglue.dev",
        "X-Title": "Glue"
      }
    },
    "local-vllm": {
      "id": "local-vllm",
      "name": "Local vLLM",
      "adapter": "openai",
      "auth": {
        "kind": "none",
        "env_var": null,
        "help_url": null
      },
      "models": {
        "local-model": {
          "id": "local-model",
          "name": "Local Model",
          "api_id": "local-model",
          "recommended": false,
          "default": false,
          "enabled": true,
          "capabilities": [
            "chat",
            "json",
            "local"
          ],
          "context_window": null,
          "max_output_tokens": null,
          "speed": "depends_on_hardware",
          "cost": "local",
          "notes": "Rename this entry to the model served by vLLM, LM Studio, or another local gateway.",
          "reasoning": null
        }
      },
      "compatibility": "vllm",
      "enabled": false,
      "base_url": "http://localhost:8000/v1",
      "docs_url": null,
      "request_headers": {}
    }
  }
}
''';

final ModelCatalog bundledCatalog = ModelCatalogMapper.fromJson(
  _bundledCatalogJson,
);
