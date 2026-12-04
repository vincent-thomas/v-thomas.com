---
title: 'cloud for agents from first principles'
date: 2026-11-24
description: 'An Einstein-level model with no tools is useless.'
draft: false
cover: '/images/cloud-for-agents-cover.webp'
coverAlt: 'White hand reaching toward line drawings of a face, circuits, and hexagons on a blue background, with yellow wires and a block of small text.'
---

An Einstein-level model with no tools is useless. It can reason about anything and do nothing. That's the part of the agent conversation I think people underrate. We argue about which model is smartest, but an agent is only as powerful as the tools you give it. And the most fundamental tool there is, a computer, is still built for humans.

## The timing

A few years ago agents couldn't do much with a computer even if you gave them one. Now they plan, write code, run it, read the errors, and try again for hours. The models got exponentially better in every way. The infrastructure underneath hasn't kept up.

We have agents that could do a lot more, running on a stack that was designed for a person clicking around in a console. Far from ideal\.\.\.

## Why a sandbox isn't enough

A sandbox is an abstraction of compute. Someone already decided what the agent can and can't do, and wrapped a real machine in a smaller, safer interface.

That's useful, but abstractions cap what's possible. If tools are what make a model powerful, then every layer you put between the agent and the computer is a limit on the agent. I'd rather give it the real thing and design the safety around that.

The agent is smart enough for the task, but it gets stuck on the environment. Give it a test suite that needs a complicated setup, with databases, services, and real networking, and it spends its time fighting the sandbox instead of running the tests. Ask it to run a benchmark and the numbers mean nothing, because it's measuring an abstraction and not the actual hardware. The model's work gets distorted, and its output becomes far less valuable.

## Rethinking compute for agents from first principles

Most of the cloud wasn't designed so much as inherited, layer by layer, for a human sitting in front of a console. Designing the right interface for an entirely new kind of compute consumer requires going back to first principles. Agents don't click through web dashboards; they speak MCP, run CLIs, and use SSH. Getting onboarded and putting compute to work should be as simple as pointing an agent at a command, like `ssh try.vers.sh`, and letting it figure out the rest.

Once connected, agents use infrastructure nothing like humans do. They don't want a single persistent server kept around; they need hundreds of environments spun up simultaneously for seconds or minutes at a time. Because agents work by trying things, they also need direct control over machine state, the ability to checkpoint an entire environment, branch it to test five approaches in parallel, and cleanly roll back the four that fail.

Supporting that workflow means rethinking both safety and scale. An agent is autonomous and untrusted at the same time, so it needs a real machine with isolation built around that reality, not a restricted, smaller box. And the guardrails have to match its pace: agents retry, fan out, and never sleep, which means quotas and pricing built for human speed only get in the way.

Build compute up from agents' needs and you end up somewhere very different from today's cloud. Not because the old one is bad, but because it was built for a different user, and that user is about to stop being the main one. Agents are going to do a huge share of the world's software work. The models will keep getting smarter either way, but intelligence without the right environment hits a ceiling fast. Agents have gotten powerful enough to deserve great tools.
