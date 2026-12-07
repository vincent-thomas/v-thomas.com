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

A few years ago, agents couldn't do much with a computer even if you gave them one. Now they plan, write code, run it, read the errors, and try again for hours, while the infrastructure under them hasn't changed much.

We have agents that could do a lot more, running on a stack built for a human operator. Far from ideal\.\.\.

## Why a sandbox isn't enough

Most agent sandboxes give the model a restricted slice of compute instead of an actual machine. Someone already decided what the agent can and can't do, locking it into a pre-baked container without root, background services, or real networking.

That feels safe, but every restriction you put between the agent and the OS is a cap on what the agent can solve. If tools are what make a model powerful, I'd rather give it a full Linux machine and put the isolation boundary around the VM instead of inside it.

Otherwise the agent is smart enough for the task, but gets stuck on the environment. Give it a test suite that needs databases, Docker, custom daemons, and real networking, and it spends its tokens fighting missing permissions instead of fixing the bug. The model isn't the bottleneck; the box you put it in is.

## Rethinking compute for agents from first principles

Most of the cloud wasn't designed so much as inherited, layer by layer, for a human sitting in front of a console. Designing the right interface for an entirely new kind of compute consumer requires going back to first principles. Agents don't click through web dashboards; they speak MCP, run CLIs, and use SSH. Getting onboarded and putting compute to work should be as simple as pointing an agent at a command, like `ssh try.vers.sh`, and letting it figure out the rest.

Once connected, agents use infrastructure nothing like humans do. They don't want a single persistent server kept around; they need tens or hundreds of VMs spun up on demand, whether to shard hundreds of thousands of tests across a fleet for a feedback loop that takes seconds instead of an hour, or to try ideas in parallel. Because agents work by trying things, they also need direct control over machine state: the ability to checkpoint a configured VM, branch it to test five approaches at once, and cleanly roll back the four that fail.

Supporting that workflow means rethinking both safety and scale. An agent is autonomous and untrusted at the same time, so the isolation has to hold even when the guest has root on its own machine. And the guardrails have to match its pace: agents retry, fan out, and never sleep, which means quotas and pricing built for human speed only get in the way.

Agents have gotten powerful enough to deserve great tools.
