#!/usr/bin/env ts-node
/**
 * AI-driven deployment orchestrator
 * 
 * 1. Checks out latest repos
 * 2. Reads metrics from last deployment
 * 3. Calls LLM to adjust queue worker counts and parameters
 * 4. Generates new deployment configs
 * 5. Applies configuration
 */

import * as fs from 'fs';
import * as path from 'path';
import { execSync } from 'child_process';
import * as yaml from 'js-yaml';
import { loadQueuesConfig } from '../scripts/generate-config';

const PROJECT_ROOT = path.join(__dirname, '..');
const METRICS_DIR = path.join(PROJECT_ROOT, 'metrics', 'last_deploy');
const QUEUES_CONFIG = path.join(PROJECT_ROOT, 'deployment', 'queues.yml');

interface QueueMetrics {
  ready_avg: number;
  in_progress?: number;
  dead_count?: number;
  done_count?: number;
  dead_rate: number;
  proc_latency_p95: number;
}

interface MetricsSnapshot {
  queues: {
    [name: string]: QueueMetrics;
  };
  services?: {
    [name: string]: {
      [metric: string]: {
        value: number;
        ts: string;
      };
    };
  };
}

interface QueueConfig {
  name: string;
  base_path: string;
  handler: string;
  workers: {
    count: number;
    max_jobs: number;
    batch: number;
    vis_timeout: string;
    max_retries: number;
  };
}

interface QueuesConfig {
  queues: QueueConfig[];
}

function loadMetrics(): MetricsSnapshot | null {
  const queuesFile = path.join(METRICS_DIR, 'queues.json');
  const servicesFile = path.join(METRICS_DIR, 'services.json');
  
  if (!fs.existsSync(queuesFile)) {
    console.warn('⚠ No metrics found. Using default configuration.');
    return null;
  }
  
  const queues = JSON.parse(fs.readFileSync(queuesFile, 'utf8'));
  let services = {};
  
  if (fs.existsSync(servicesFile)) {
    services = JSON.parse(fs.readFileSync(servicesFile, 'utf8'));
  }
  
  return { queues: queues.queues || {}, services: services.services || {} };
}

async function callAiPlanner(
  metrics: MetricsSnapshot | null,
  queuesConfig: QueuesConfig
): Promise<QueuesConfig> {
  const maxTotalWorkers = parseInt(process.env.MAX_TOTAL_WORKERS || '20', 10);
  
  // Build prompt for LLM
  const metricsStr = metrics
    ? JSON.stringify(metrics, null, 2)
    : 'No metrics available (first deployment)';
  
  const queuesStr = yaml.dump(queuesConfig, { indent: 2 });
  
  const prompt = `You are an SRE for a file-based queue system (VibeQueue). Your job is to optimize worker counts and parameters based on metrics.

Current queue configuration:
${queuesStr}

Last deployment metrics:
${metricsStr}

Rules:
- Increase workers on queues where ready_avg is high (>100) and dead_rate is low (<0.05)
- Decrease workers where ready_avg is low (<10) and dead_rate is high (>0.1)
- Keep total workers under ${maxTotalWorkers}
- Adjust batch size: larger batches (50-100) for high-throughput queues, smaller (10-20) for low-latency queues
- Adjust vis_timeout: longer for slow operations (300s+), shorter for fast ones (60-120s)
- Never set workers.count to 0
- Never exceed max_retries of 10

Return ONLY valid YAML matching this structure:
queues:
  - name: <queue-name>
    base_path: <path>
    handler: <handler-path>
    workers:
      count: <number>
      max_jobs: <number>
      batch: <number>
      vis_timeout: <duration>
      max_retries: <number>

Do not include any explanation or markdown formatting, just the YAML.`;

  // Call LLM (OpenAI or Anthropic)
  const apiKey = process.env.OPENAI_API_KEY || process.env.ANTHROPIC_API_KEY;
  if (!apiKey) {
    console.warn('⚠ No LLM API key found. Using current configuration without AI adjustments.');
    return queuesConfig;
  }

  try {
    let response: string;
    
    if (process.env.OPENAI_API_KEY) {
      // Use OpenAI
      const { default: OpenAI } = await import('openai');
      const openai = new OpenAI({ apiKey: process.env.OPENAI_API_KEY });
      
      const completion = await openai.chat.completions.create({
        model: process.env.OPENAI_MODEL || 'gpt-4-turbo-preview',
        messages: [
          {
            role: 'system',
            content: 'You are an expert SRE optimizing queue worker configurations. Return only valid YAML, no explanations.',
          },
          { role: 'user', content: prompt },
        ],
        temperature: 0.3,
      });
      
      response = completion.choices[0]?.message?.content || '';
    } else if (process.env.ANTHROPIC_API_KEY) {
      // Use Anthropic
      const { default: Anthropic } = await import('@anthropic-ai/sdk');
      const anthropic = new Anthropic({ apiKey: process.env.ANTHROPIC_API_KEY });
      
      const message = await anthropic.messages.create({
        model: process.env.ANTHROPIC_MODEL || 'claude-3-5-sonnet-20241022',
        max_tokens: 2048,
        messages: [
          {
            role: 'user',
            content: prompt,
          },
        ],
      });
      
      response = message.content[0]?.type === 'text' ? message.content[0].text : '';
    } else {
      throw new Error('No LLM provider configured');
    }
    
    // Extract YAML from response (remove markdown code blocks if present)
    let yamlContent = response.trim();
    if (yamlContent.includes('```')) {
      const match = yamlContent.match(/```(?:yaml)?\n([\s\S]*?)\n```/);
      if (match) {
        yamlContent = match[1];
      }
    }
    
    const updatedConfig = yaml.load(yamlContent) as QueuesConfig;
    
    // Validate structure
    if (!updatedConfig || !updatedConfig.queues || !Array.isArray(updatedConfig.queues)) {
      throw new Error('Invalid YAML structure returned by LLM');
    }
    
    // Preserve base_path and handler from original config (LLM shouldn't change these)
    updatedConfig.queues = updatedConfig.queues.map((updatedQueue) => {
      const originalQueue = queuesConfig.queues.find((q) => q.name === updatedQueue.name);
      if (originalQueue) {
        return {
          ...updatedQueue,
          base_path: originalQueue.base_path,
          handler: originalQueue.handler,
        };
      }
      return updatedQueue;
    });
    
    console.log('✅ AI planner adjusted configuration');
    return updatedConfig;
  } catch (error) {
    console.error('❌ Error calling AI planner:', error);
    console.warn('⚠ Falling back to current configuration');
    return queuesConfig;
  }
}

async function main() {
  console.log('🤖 Starting AI deployment orchestrator...\n');
  
  // 1. Pull latest repos
  console.log('📥 Pulling latest repos...');
  try {
    const reposDir = path.join(PROJECT_ROOT, 'repos');
    if (fs.existsSync(path.join(reposDir, 'loveops-world-model', '.git'))) {
      execSync('git submodule update --init --recursive', {
        cwd: PROJECT_ROOT,
        stdio: 'inherit',
      });
      execSync('git submodule foreach git pull origin main', {
        cwd: PROJECT_ROOT,
        stdio: 'inherit',
      });
      console.log('  ✓ Repos updated\n');
    } else {
      console.log('  ⚠ No submodules found. Skipping repo update.\n');
    }
  } catch (error) {
    console.warn('  ⚠ Error updating repos:', error);
    console.warn('  Continuing with existing repos...\n');
  }
  
  // 2. Load metrics + current config
  console.log('📊 Loading metrics and configuration...');
  const metrics = loadMetrics();
  const queuesConfig = loadQueuesConfig();
  console.log('  ✓ Configuration loaded\n');
  
  // 3. AI-based adjustment
  console.log('🧠 Consulting AI planner...');
  const updatedQueues = await callAiPlanner(metrics, queuesConfig);
  
  // 4. Write new config
  console.log('\n💾 Writing updated configuration...');
  const updatedYaml = yaml.dump(updatedQueues, { indent: 2 });
  fs.writeFileSync(QUEUES_CONFIG, updatedYaml, 'utf8');
  console.log(`  ✓ Updated ${QUEUES_CONFIG}\n`);
  
  // 5. Re-generate docker-compose / systemd overrides
  console.log('🔧 Generating deployment configs...');
  execSync('pnpm ts-node scripts/generate-config.ts', {
    cwd: PROJECT_ROOT,
    stdio: 'inherit',
  });
  console.log('  ✓ Configs generated\n');
  
  // 6. Apply config (if not in dry-run mode)
  if (process.env.DRY_RUN !== 'true') {
    console.log('🚀 Applying configuration...');
    execSync('bash scripts/apply-config.sh', {
      cwd: PROJECT_ROOT,
      stdio: 'inherit',
    });
    console.log('  ✓ Deployment complete\n');
  } else {
    console.log('  ⚠ DRY_RUN mode - skipping deployment\n');
  }
  
  console.log('✅ Orchestration complete!');
}

if (require.main === module) {
  main().catch((err) => {
    console.error('❌ Orchestration failed:', err);
    process.exit(1);
  });
}

export { loadMetrics, callAiPlanner };

